from __future__ import annotations
import uuid
import base64
import binascii
import io
import json
import secrets
from contextlib import asynccontextmanager
from datetime import date, datetime, timedelta
from fastapi import Depends, FastAPI, HTTPException, Query, Request, UploadFile
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from PIL import Image, UnidentifiedImageError
from pydantic import BaseModel, Field
from apscheduler.schedulers.asyncio import AsyncIOScheduler
from apscheduler.triggers.interval import IntervalTrigger
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession
from webauthn.helpers import bytes_to_base64url
from app.config import get_settings
from app.db import Base, SessionLocal, engine, get_db
from app.db_models import AiProviderSetting, AppProfile, AcademicTerm, Course, CourseRule, CourseSession, CustomSchedule, ManualCourse, Grade, GradeAiAnalysis, PasskeyCredential, PeriodTime, TimetableNote
from app.schemas import AiConnectionTestOut, AiModelListOut, AiModelLookupInput, AiModelSelectionInput, AiProviderSettingInput, ApiError, ApiResponse, AppProfileInput, AppProfileOut, AuthMeOut, CourseSessionOut, CustomScheduleInput, CustomScheduleOut, GradeImportConfirmInput, GradeImportItem, GradeImportPreviewOut, ManualCourseInput, ManualCourseOut, GradeOut, LoginRequest, PasskeyCredentialOut, PasskeyDeleteRequest, PasskeyRegistrationOptionsRequest, PasskeyVerificationRequest, PeriodTimeInput, PeriodTimeOut, TermOut, TermStartDateInput
from app.ai_analysis import AiConfigurationError, AiHistoryBusyError, AiServiceError, clear_grade_ai_analyses, delete_ai_setting, list_available_models, list_grade_ai_analyses, migrate_legacy_apikey_fun_setting, refresh_saved_models, save_ai_setting, select_saved_model, setting_out, test_ai_connection
from app.ai_jobs import AiJobConflictError, AiJobError, cancel_job, create_or_reuse_job, get_job, synchronous_analysis
from app.security import client_ip, create_session, csrf_request_is_allowed, destroy_session, find_valid_session, login_rate_limiter, verify_admin_password
from app.passkeys import PasskeyError, authentication_options, consume_challenge, issue_challenge, owner_for, registration_options, verify_authentication, verify_registration
from app.life import router as life_router
from app.grade_associations import grade_associations
from app.services import import_grades, import_printed_timetable, period_times, plan_grade_import, rebuild_sessions, set_period_time, set_term_start_date, ensure_local_term, ensure_period_times
from app.importers.academic_files import ImportParseError, RawGrade, parse_grade_file, parse_printed_timetable_xls_document, parse_printed_timetable_document, parse_week_expression

def response(data=None, error: ApiError | None = None, request_id: str | None = None):
    return ApiResponse(success=error is None, data=data, error=error, request_id=request_id or str(uuid.uuid4()), server_time=datetime.utcnow())

async def cleanup_expired_custom_schedules(reference_date: date | None = None) -> int:
    """每周清理一次超过七天的过期自定义安排，不触碰课程或未来安排。"""
    cutoff = (reference_date or date.today()) - timedelta(days=7)
    async with SessionLocal() as db:
        rows = (await db.scalars(select(CustomSchedule).where(CustomSchedule.scheduled_date < cutoff))).all()
        for item in rows:
            await db.delete(item)
        await db.commit()
        return len(rows)

@asynccontextmanager
async def lifespan(_app: FastAPI):
    if get_settings().auto_create_schema:
        async with engine.begin() as connection: await connection.run_sync(Base.metadata.create_all)
    scheduler = AsyncIOScheduler()
    scheduler.add_job(
        cleanup_expired_custom_schedules,
        trigger=IntervalTrigger(days=7),
        id="cleanup_expired_custom_schedules",
        replace_existing=True,
    )
    scheduler.start()
    try:
        yield
    finally:
        if scheduler.running:
            scheduler.shutdown(wait=False)
        await engine.dispose()
app=FastAPI(title="航的助手 · Hand Helper", version="0.2.0", lifespan=lifespan)
app.include_router(life_router)
app.add_middleware(CORSMiddleware, allow_origins=get_settings().cors_origin_list, allow_credentials=True, allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"], allow_headers=["Content-Type", "Idempotency-Key"])

PUBLIC_API_PATHS = {
    "/api/auth/login", "/api/v1/auth/login",
    "/api/auth/passkey/options", "/api/v1/auth/passkey/options",
    "/api/auth/passkey/verify", "/api/v1/auth/passkey/verify",
}
AUTH_RESPONSE_PATHS = {
    "/api/auth/login", "/api/v1/auth/login", "/api/auth/logout", "/api/v1/auth/logout",
    "/api/auth/me", "/api/v1/auth/me",
    "/api/auth/passkey/options", "/api/v1/auth/passkey/options",
    "/api/auth/passkey/verify", "/api/v1/auth/passkey/verify",
    "/api/auth/passkey/registration/options", "/api/v1/auth/passkey/registration/options",
    "/api/auth/passkey/registration/verify", "/api/v1/auth/passkey/registration/verify",
}


@app.middleware("http")
async def session_auth_middleware(request: Request, call_next):
    """One guard for all private APIs; no endpoint repeats bearer-token checks."""
    path = request.url.path
    if path.startswith("/api/") and request.method != "OPTIONS":
        if not csrf_request_is_allowed(request):
            return JSONResponse(
                status_code=403,
                content=response(error=ApiError(code="CSRF_FAILED", message="请求来源校验失败"), request_id=request.headers.get("X-Request-ID")).model_dump(mode="json"),
            )
        if path not in PUBLIC_API_PATHS:
            raw_session_id = request.cookies.get(get_settings().session_cookie_name)
            async with SessionLocal() as db:
                session = await find_valid_session(db, raw_session_id)
            if session is None:
                return JSONResponse(
                    status_code=401,
                    content=response(error=ApiError(code="UNAUTHORIZED", message="登录状态已失效，请重新登录"), request_id=request.headers.get("X-Request-ID")).model_dump(mode="json"),
                )
            request.state.session_id = raw_session_id
    result = await call_next(request)
    if path in AUTH_RESPONSE_PATHS or path.startswith("/api/v1/life/") or path == "/api/v1/grades/course-associations":
        result.headers["Cache-Control"] = "no-store, private"
        result.headers["Pragma"] = "no-cache"
    return result

@app.exception_handler(HTTPException)
async def http_error_handler(request: Request, exc: HTTPException):
    return JSONResponse(status_code=exc.status_code, content=response(error=ApiError(code="UNAUTHORIZED" if exc.status_code == 401 else "REQUEST_ERROR", message=str(exc.detail)), request_id=request.headers.get("X-Request-ID")).model_dump(mode="json"))
@app.exception_handler(RequestValidationError)
async def validation_error_handler(request: Request, _exc: RequestValidationError):
    return JSONResponse(status_code=422, content=response(error=ApiError(code="REQUEST_ERROR", message="请求参数无效，请检查必填项和格式"), request_id=request.headers.get("X-Request-ID")).model_dump(mode="json"))
@app.get("/health")
async def health(): return {"status":"ok"}


def passkeys_settings():
    settings = get_settings()
    if not settings.webauthn_enabled:
        raise HTTPException(404, "通行密钥登录尚未启用")
    if not settings.webauthn_origin_list:
        raise HTTPException(503, "通行密钥来源尚未配置")
    return settings


async def authenticated_response(db: AsyncSession) -> JSONResponse:
    settings = get_settings()
    raw_session_id = await create_session(db)
    result = JSONResponse(content=response({"authenticated": True, "username": settings.admin_username}).model_dump(mode="json"))
    result.set_cookie(
        key=settings.session_cookie_name,
        value=raw_session_id,
        max_age=settings.session_max_age,
        httponly=True,
        secure=settings.session_cookie_secure,
        samesite="lax",
        path="/",
    )
    return result


@app.post("/api/auth/login", include_in_schema=False)
@app.post("/api/v1/auth/login")
async def app_login(body: LoginRequest, request: Request, db: AsyncSession = Depends(get_db)):
    settings = get_settings()
    username = body.username.strip()
    remote = client_ip(request)
    if not username or not login_rate_limiter.allowed(remote, username):
        raise HTTPException(429, "登录尝试过于频繁，请五分钟后再试")
    # Always verify the configured hash, even for a wrong username, to keep the
    # public failure path uniform and avoid making account existence observable.
    valid_password = verify_admin_password(body.password)
    # compare_digest() only accepts ASCII str values.  Compare UTF-8 bytes so a
    # malformed/non-ASCII login name remains an ordinary 401 rather than 500.
    username_matches = secrets.compare_digest(
        username.encode("utf-8"), settings.admin_username.encode("utf-8")
    )
    if not username_matches or not valid_password:
        login_rate_limiter.record_failure(remote, username)
        raise HTTPException(401, "用户名或密码错误")
    login_rate_limiter.clear(remote, username)
    return await authenticated_response(db)


@app.post("/api/auth/passkey/options", include_in_schema=False)
@app.post("/api/v1/auth/passkey/options")
async def passkey_authentication_options(db: AsyncSession = Depends(get_db)):
    settings = passkeys_settings()
    challenge_id, challenge = await issue_challenge(db, "authentication", settings)
    return response({"challenge_id": challenge_id, "public_key": authentication_options(settings=settings, challenge=challenge)})


@app.post("/api/auth/passkey/verify", include_in_schema=False)
@app.post("/api/v1/auth/passkey/verify")
async def passkey_authentication_verify(body: PasskeyVerificationRequest, request: Request, db: AsyncSession = Depends(get_db)):
    settings = passkeys_settings()
    remote = client_ip(request)
    if not login_rate_limiter.allowed(remote, "passkey"):
        raise HTTPException(429, "登录尝试过于频繁，请五分钟后再试")
    try:
        challenge = await consume_challenge(db, body.challenge_id, "authentication")
        credential_id = body.credential.get("id")
        if not isinstance(credential_id, str):
            raise PasskeyError("通行密钥响应无效")
        stored = await db.scalar(select(PasskeyCredential).where(PasskeyCredential.credential_id == credential_id))
        owner = await owner_for(db)
        response_payload = body.credential.get("response")
        user_handle = response_payload.get("userHandle") if isinstance(response_payload, dict) else None
        if stored is None or not isinstance(user_handle, str) or not secrets.compare_digest(user_handle, owner.user_handle):
            raise PasskeyError("通行密钥不匹配")
        verified = verify_authentication(credential=body.credential, expected_challenge=challenge, settings=settings, stored=stored)
    except PasskeyError:
        login_rate_limiter.record_failure(remote, "passkey")
        raise HTTPException(401, "通行密钥验证失败，请重试") from None
    stored.sign_count = verified.new_sign_count
    stored.last_used_at = datetime.utcnow()
    await db.commit()
    login_rate_limiter.clear(remote, "passkey")
    return await authenticated_response(db)


@app.post("/api/auth/passkey/registration/options", include_in_schema=False)
@app.post("/api/v1/auth/passkey/registration/options")
async def passkey_registration_options(body: PasskeyRegistrationOptionsRequest, db: AsyncSession = Depends(get_db)):
    settings = passkeys_settings()
    if not verify_admin_password(body.password):
        raise HTTPException(401, "当前密码错误")
    owner = await owner_for(db)
    credentials = list((await db.scalars(select(PasskeyCredential).order_by(PasskeyCredential.id))).all())
    challenge_id, challenge = await issue_challenge(db, "registration", settings)
    return response({
        "challenge_id": challenge_id,
        "public_key": registration_options(settings=settings, owner=owner, challenge=challenge, credentials=credentials),
        "label": body.label.strip(),
    })


@app.post("/api/auth/passkey/registration/verify", include_in_schema=False)
@app.post("/api/v1/auth/passkey/registration/verify")
async def passkey_registration_verify(body: PasskeyVerificationRequest, db: AsyncSession = Depends(get_db)):
    settings = passkeys_settings()
    try:
        challenge = await consume_challenge(db, body.challenge_id, "registration")
        verified = verify_registration(credential=body.credential, expected_challenge=challenge, settings=settings)
    except PasskeyError:
        raise HTTPException(422, "通行密钥注册失败，请重试") from None
    credential_id = verified.credential_id
    credential_id_text = bytes_to_base64url(credential_id)
    if await db.scalar(select(PasskeyCredential.id).where(PasskeyCredential.credential_id == credential_id_text)):
        raise HTTPException(409, "该通行密钥已添加")
    response_payload = body.credential.get("response")
    transports = response_payload.get("transports", []) if isinstance(response_payload, dict) else []
    if not isinstance(transports, list) or not all(isinstance(item, str) for item in transports):
        transports = []
    credential = PasskeyCredential(
        credential_id=credential_id_text,
        public_key=bytes_to_base64url(verified.credential_public_key),
        sign_count=verified.sign_count,
        transports_json=json.dumps(transports),
        device_type=verified.credential_device_type.value,
        backed_up=verified.credential_backed_up,
        label=(body.label or "此设备").strip() or "此设备",
    )
    db.add(credential)
    await db.commit()
    await db.refresh(credential)
    return response(PasskeyCredentialOut.model_validate(credential))


@app.get("/api/v1/auth/passkeys")
async def list_passkeys(db: AsyncSession = Depends(get_db)):
    rows = list((await db.scalars(select(PasskeyCredential).order_by(PasskeyCredential.created_at.desc()))).all())
    return response([PasskeyCredentialOut.model_validate(item) for item in rows])


@app.delete("/api/v1/auth/passkeys/{credential_id}")
async def delete_passkey(credential_id: int, body: PasskeyDeleteRequest, db: AsyncSession = Depends(get_db)):
    if not verify_admin_password(body.password):
        raise HTTPException(401, "当前密码错误")
    credential = await db.get(PasskeyCredential, credential_id)
    if credential is None:
        raise HTTPException(404, "通行密钥不存在")
    await db.delete(credential)
    await db.commit()
    return response({"deleted": True})


@app.post("/api/auth/logout", include_in_schema=False)
@app.post("/api/v1/auth/logout")
async def logout(request: Request, db: AsyncSession = Depends(get_db)):
    await destroy_session(db, getattr(request.state, "session_id", None))
    result = JSONResponse(content=response({"logged_out": True}).model_dump(mode="json"))
    result.delete_cookie(key=get_settings().session_cookie_name, path="/", secure=get_settings().session_cookie_secure, httponly=True, samesite="lax")
    return result


@app.get("/api/auth/me", include_in_schema=False)
@app.get("/api/v1/auth/me")
async def auth_me():
    return response(AuthMeOut(username=get_settings().admin_username))
def profile_out(profile: AppProfile | None) -> AppProfileOut:
    return AppProfileOut(
        display_name=profile.display_name if profile else "用户",
        avatar_data_url=profile.avatar_data_url if profile else None,
        timetable_background_data_url=profile.timetable_background_data_url if profile else None,
        home_wallpaper_data_url=profile.home_wallpaper_data_url if profile else None,
        analysis_wallpaper_data_url=profile.analysis_wallpaper_data_url if profile else None,
        settings_wallpaper_data_url=profile.settings_wallpaper_data_url if profile else None,
    )
def validate_avatar_data_url(value: str | None) -> str | None:
    if value is None:
        return None
    prefixes = ("data:image/png;base64,", "data:image/jpeg;base64,", "data:image/webp;base64,")
    prefix = next((item for item in prefixes if value.startswith(item)), None)
    if not prefix:
        raise ValueError("头像仅支持 PNG、JPEG 或 WebP 图片")
    try:
        image_bytes = base64.b64decode(value[len(prefix):], validate=True)
    except (binascii.Error, ValueError):
        raise ValueError("头像文件格式无效") from None
    if not image_bytes or len(image_bytes) > 1_000_000:
        raise ValueError("头像图片需大于 0 且不超过 1 MB")
    expected_formats = {
        "data:image/png;base64,": "PNG",
        "data:image/jpeg;base64,": "JPEG",
        "data:image/webp;base64,": "WEBP",
    }
    try:
        with Image.open(io.BytesIO(image_bytes)) as image:
            image_format = image.format
            width, height = image.size
            image.verify()
    except (Image.DecompressionBombError, UnidentifiedImageError, OSError, ValueError):
        raise ValueError("头像文件格式无效") from None
    if image_format != expected_formats[prefix]:
        raise ValueError("头像文件格式与声明不一致")
    if width != height:
        raise ValueError("头像必须为 1:1 正方形图片")
    if width > 1024:
        raise ValueError("头像边长不能超过 1024 像素")
    return value

def validate_timetable_background_data_url(value: str | None, label: str = "课表背景") -> str | None:
    if value is None:
        return None
    prefixes = ("data:image/png;base64,", "data:image/jpeg;base64,", "data:image/webp;base64,")
    prefix = next((item for item in prefixes if value.startswith(item)), None)
    if not prefix:
        raise ValueError(f"{label}仅支持 PNG、JPEG 或 WebP 图片")
    try:
        image_bytes = base64.b64decode(value[len(prefix):], validate=True)
    except (binascii.Error, ValueError):
        raise ValueError(f"{label}文件格式无效") from None
    if not image_bytes or len(image_bytes) > 1_000_000:
        raise ValueError(f"{label}需大于 0 且不超过 1 MB")
    expected_formats = {
        "data:image/png;base64,": "PNG",
        "data:image/jpeg;base64,": "JPEG",
        "data:image/webp;base64,": "WEBP",
    }
    try:
        with Image.open(io.BytesIO(image_bytes)) as image:
            image_format = image.format
            width, height = image.size
            image.verify()
    except (Image.DecompressionBombError, UnidentifiedImageError, OSError, ValueError):
        raise ValueError(f"{label}文件格式无效") from None
    if image_format != expected_formats[prefix]:
        raise ValueError(f"{label}文件格式与声明不一致")
    if width * 16 != height * 9:
        raise ValueError(f"{label}必须为 9:16 图片")
    if width > 900 or height > 1600:
        raise ValueError(f"{label}尺寸不能超过 900 × 1600 像素")
    return value
@app.get("/api/v1/profile")
async def get_profile(db: AsyncSession = Depends(get_db)):
    profile = await db.scalar(select(AppProfile).order_by(AppProfile.id).limit(1))
    return response(profile_out(profile))
@app.put("/api/v1/profile")
async def update_profile(body: AppProfileInput, db: AsyncSession = Depends(get_db)):
    profile = await db.scalar(select(AppProfile).order_by(AppProfile.id).limit(1))
    if profile is None:
        profile = AppProfile(display_name=body.display_name)
        db.add(profile)
    else:
        profile.display_name = body.display_name
    if "avatar_data_url" in body.model_fields_set:
        try:
            profile.avatar_data_url = validate_avatar_data_url(body.avatar_data_url)
        except ValueError as exc:
            raise HTTPException(422, str(exc))
    if "timetable_background_data_url" in body.model_fields_set:
        try:
            profile.timetable_background_data_url = validate_timetable_background_data_url(body.timetable_background_data_url)
        except ValueError as exc:
            raise HTTPException(422, str(exc))
    if "home_wallpaper_data_url" in body.model_fields_set:
        try:
            profile.home_wallpaper_data_url = validate_timetable_background_data_url(body.home_wallpaper_data_url, "首页壁纸")
        except ValueError as exc:
            raise HTTPException(422, str(exc))
    if "analysis_wallpaper_data_url" in body.model_fields_set:
        try:
            profile.analysis_wallpaper_data_url = validate_timetable_background_data_url(body.analysis_wallpaper_data_url, "分析页壁纸")
        except ValueError as exc:
            raise HTTPException(422, str(exc))
    if "settings_wallpaper_data_url" in body.model_fields_set:
        try:
            profile.settings_wallpaper_data_url = validate_timetable_background_data_url(body.settings_wallpaper_data_url, "设置页壁纸")
        except ValueError as exc:
            raise HTTPException(422, str(exc))
    await db.commit()
    await db.refresh(profile)
    return response(profile_out(profile))

@app.get("/api/v1/custom-schedules")
async def list_custom_schedules(scheduled_date: date | None = None, db: AsyncSession = Depends(get_db)):
    query = select(CustomSchedule)
    if scheduled_date is not None:
        query = query.where(CustomSchedule.scheduled_date == scheduled_date)
    rows = (await db.scalars(query.order_by(CustomSchedule.scheduled_date, CustomSchedule.scheduled_time, CustomSchedule.id))).all()
    return response([CustomScheduleOut.model_validate(item) for item in rows])

@app.post("/api/v1/custom-schedules")
async def create_custom_schedule(body: CustomScheduleInput, db: AsyncSession = Depends(get_db)):
    title = body.title.strip()
    if not title:
        raise HTTPException(422, "安排事项不能为空")
    if body.scheduled_date < date.today():
        raise HTTPException(422, "不能添加今天之前的安排")
    item = CustomSchedule(title=title, scheduled_date=body.scheduled_date, scheduled_time=body.scheduled_time)
    db.add(item)
    await db.commit()
    await db.refresh(item)
    return response(CustomScheduleOut.model_validate(item))

async def existing_custom_schedule(schedule_id: int, db: AsyncSession) -> CustomSchedule:
    item = await db.scalar(select(CustomSchedule).where(CustomSchedule.id == schedule_id))
    if item is None:
        raise HTTPException(404, "安排不存在")
    return item

@app.patch("/api/v1/custom-schedules/{schedule_id}")
async def update_custom_schedule(schedule_id: int, body: CustomScheduleInput, db: AsyncSession = Depends(get_db)):
    item = await existing_custom_schedule(schedule_id, db)
    title = body.title.strip()
    if not title:
        raise HTTPException(422, "安排事项不能为空")
    if body.scheduled_date < date.today():
        raise HTTPException(422, "不能设置今天之前的安排")
    item.title = title
    item.scheduled_date = body.scheduled_date
    item.scheduled_time = body.scheduled_time
    await db.commit()
    await db.refresh(item)
    return response(CustomScheduleOut.model_validate(item))

@app.delete("/api/v1/custom-schedules/{schedule_id}")
async def delete_custom_schedule(schedule_id: int, db: AsyncSession = Depends(get_db)):
    item = await existing_custom_schedule(schedule_id, db)
    await db.delete(item)
    await db.commit()
    return response({"deleted": True})

async def validated_manual_course_values(body: ManualCourseInput, db: AsyncSession) -> dict[str, object]:
    course_name = body.course_name.strip()
    week_expression = body.week_expression.strip()
    if not course_name:
        raise HTTPException(422, "课程名称不能为空")
    try:
        weeks = parse_week_expression(week_expression)
    except ImportParseError as exc:
        raise HTTPException(422, f"周次规则无法识别：{exc}") from None
    if not weeks or min(weeks) < 1 or max(weeks) > 20 or len(weeks) > 20:
        raise HTTPException(422, "手动课程仅支持第 1 至第 20 周，且最多选择 20 周")
    term = await db.get(AcademicTerm, body.term_id)
    if term is None:
        raise HTTPException(404, "学期不存在")
    if term.start_date is None:
        raise HTTPException(422, "请先在时间设置中配置该学期第一周的周一日期")
    configured_periods = {item.period_number for item in (await db.scalars(select(PeriodTime))).all()}
    if body.start_period not in configured_periods or body.end_period not in configured_periods:
        raise HTTPException(422, "所选节次尚未配置上课时间")
    return {
        "term_id": body.term_id,
        "course_name": course_name,
        "teacher": body.teacher.strip() if body.teacher and body.teacher.strip() else None,
        "classroom": body.classroom.strip() if body.classroom and body.classroom.strip() else None,
        "weekday": body.weekday,
        "start_period": body.start_period,
        "end_period": body.end_period,
        "week_expression": week_expression,
    }

async def existing_manual_course(course_id: int, db: AsyncSession) -> ManualCourse:
    course = await db.scalar(select(ManualCourse).where(ManualCourse.id == course_id))
    if course is None:
        raise HTTPException(404, "手动课程不存在")
    return course

@app.get("/api/v1/manual-courses")
async def list_manual_courses(term_id: int | None = None, db: AsyncSession = Depends(get_db)):
    query = select(ManualCourse)
    if term_id is not None:
        query = query.where(ManualCourse.term_id == term_id)
    courses = (await db.scalars(query.order_by(ManualCourse.term_id, ManualCourse.weekday, ManualCourse.start_period, ManualCourse.id))).all()
    return response([ManualCourseOut.model_validate(course) for course in courses])

@app.post("/api/v1/manual-courses")
async def create_manual_course(body: ManualCourseInput, db: AsyncSession = Depends(get_db)):
    values = await validated_manual_course_values(body, db)
    course = ManualCourse(**values)
    db.add(course)
    try:
        await db.commit()
    except Exception as exc:
        await db.rollback()
        if "uq_manual_course_rule" in str(exc).lower() or "unique constraint" in str(exc).lower():
            raise HTTPException(409, "相同的手动课程规则已经存在") from None
        raise
    await db.refresh(course)
    return response(ManualCourseOut.model_validate(course))

@app.patch("/api/v1/manual-courses/{course_id}")
async def update_manual_course(course_id: int, body: ManualCourseInput, db: AsyncSession = Depends(get_db)):
    course = await existing_manual_course(course_id, db)
    values = await validated_manual_course_values(body, db)
    for key, value in values.items():
        setattr(course, key, value)
    try:
        await db.commit()
    except Exception as exc:
        await db.rollback()
        if "uq_manual_course_rule" in str(exc).lower() or "unique constraint" in str(exc).lower():
            raise HTTPException(409, "相同的手动课程规则已经存在") from None
        raise
    await db.refresh(course)
    return response(ManualCourseOut.model_validate(course))

@app.delete("/api/v1/manual-courses/{course_id}")
async def delete_manual_course(course_id: int, db: AsyncSession = Depends(get_db)):
    course = await existing_manual_course(course_id, db)
    await db.delete(course)
    await db.commit()
    return response({"deleted": True})

@app.get("/api/v1/terms")
async def terms(db: AsyncSession=Depends(get_db)):
    # 学期仅来自用户导入的课表或成绩文件；不再请求教务系统。
    query = select(AcademicTerm).where(AcademicTerm.source_term_id >= "2024-2025-1").order_by(AcademicTerm.source_term_id)
    return response([TermOut.model_validate(row) for row in (await db.scalars(query)).all()])
@app.put("/api/v1/terms/{term_id}/start-date")
async def update_term_start_date(term_id: int, body: TermStartDateInput, db: AsyncSession = Depends(get_db)):
    try:
        return response({"sessions_generated": await set_term_start_date(db, term_id, body.start_date)})
    except ValueError as exc:
        raise HTTPException(422, str(exc))
@app.get("/api/v1/settings/period-times")
async def get_period_times(db: AsyncSession = Depends(get_db)):
    return response([PeriodTimeOut.model_validate(row) for row in await period_times(db)])
@app.put("/api/v1/settings/period-times/{period_number}")
async def update_period_time(period_number: int, body: PeriodTimeInput, db: AsyncSession = Depends(get_db)):
    try:
        return response({"sessions_generated": await set_period_time(db, period_number, body.start_time, body.end_time)})
    except ValueError as exc:
        raise HTTPException(422, str(exc))
def make_session_out(row: CourseSession, course: Course, rule: CourseRule | None = None)->CourseSessionOut:
    return CourseSessionOut(id=row.id,course_name=course.course_name,course_code=course.course_code,session_date=row.session_date,start_datetime=row.start_datetime,end_datetime=row.end_datetime,classroom=row.classroom,teacher=row.teacher,week_expression=rule.week_expression if rule else None,status=row.status,source="IMPORTED",term_id=course.term_id,class_label=course.class_label,teaching_task_id=course.teaching_task_id,teacher_details=json.loads(course.teacher_details) if course.teacher_details else None)

async def manual_course_sessions(
    db: AsyncSession,
    term_id: int | None = None,
    start_date: date | None = None,
    end_date: date | None = None,
) -> list[CourseSessionOut]:
    query = select(ManualCourse, AcademicTerm).join(AcademicTerm, AcademicTerm.id == ManualCourse.term_id)
    if term_id is not None:
        query = query.where(ManualCourse.term_id == term_id)
    period_map = {period.period_number: period for period in (await db.scalars(select(PeriodTime))).all()}
    result: list[CourseSessionOut] = []
    for course, term in (await db.execute(query.order_by(ManualCourse.id))).all():
        if term.start_date is None:
            continue
        start_period = period_map.get(course.start_period)
        end_period = period_map.get(course.end_period)
        if start_period is None or end_period is None:
            continue
        for week in sorted(parse_week_expression(course.week_expression)):
            session_day = term.start_date + timedelta(days=(week - 1) * 7 + course.weekday - 1)
            if start_date is not None and session_day < start_date:
                continue
            if end_date is not None and session_day > end_date:
                continue
            start_at = datetime.combine(session_day, datetime.strptime(start_period.start_time, "%H:%M").time())
            end_at = datetime.combine(session_day, datetime.strptime(end_period.end_time, "%H:%M").time())
            result.append(CourseSessionOut(
                id=-(course.id * 1000 + week), course_name=course.course_name, course_code="MANUAL",
                session_date=session_day, start_datetime=start_at, end_datetime=end_at,
                classroom=course.classroom, teacher=course.teacher, week_expression=course.week_expression,
                status="NORMAL", source="MANUAL", manual_course_id=course.id, term_id=course.term_id,
                weekday=course.weekday, start_period=course.start_period, end_period=course.end_period,
            ))
    return result

@app.get("/api/v1/timetable")
async def timetable(date_: str | None=None, term_id:int|None=None, db:AsyncSession=Depends(get_db)):
    query=select(CourseSession,Course,CourseRule).join(Course,Course.id==CourseSession.course_id).outerjoin(CourseRule,CourseRule.course_id==Course.id).order_by(CourseSession.start_datetime)
    target_date = datetime.fromisoformat(date_).date() if date_ else None
    if target_date: query=query.where(CourseSession.session_date==target_date)
    if term_id: query=query.where(Course.term_id==term_id)
    course_sessions = [make_session_out(a,b,c) for a,b,c in (await db.execute(query)).all()]
    manual_sessions = await manual_course_sessions(db, term_id=term_id, start_date=target_date, end_date=target_date)
    return response(sorted([*course_sessions, *manual_sessions], key=lambda item: item.start_datetime))
@app.get("/api/v1/timetable/today")
async def timetable_today(db:AsyncSession=Depends(get_db)): return await timetable(datetime.now().date().isoformat(),None,db)
@app.get("/api/v1/timetable/week")
async def timetable_week(week_start:str, db:AsyncSession=Depends(get_db)):
    start=datetime.fromisoformat(week_start).date(); end=start + timedelta(days=6)
    rows=(await db.execute(select(CourseSession,Course,CourseRule).join(Course).outerjoin(CourseRule,CourseRule.course_id==Course.id).where(CourseSession.session_date.between(start,end)).order_by(CourseSession.start_datetime))).all()
    course_sessions = [make_session_out(a,b,c) for a,b,c in rows]
    manual_sessions = await manual_course_sessions(db, start_date=start, end_date=end)
    return response(sorted([*course_sessions, *manual_sessions], key=lambda item: item.start_datetime))
class PortalTimetableEntry(BaseModel):
    index: int
    weekday: int = Field(ge=1, le=7)
    name: str = Field(min_length=1, max_length=256)
    teacher: str | None = Field(default=None, max_length=256)
    classroom: str | None = Field(default=None, max_length=256)
    classLabel: str | None = Field(default=None, max_length=256)
    weeks: list[int] = Field(min_length=1, max_length=60)
    startPeriod: int = Field(ge=1, le=13)
    endPeriod: int = Field(ge=1, le=13)


class PortalTimetableImport(BaseModel):
    term: str
    week: str
    entries: list[PortalTimetableEntry] = Field(min_length=1, max_length=500)
    notes: list[str] = Field(default_factory=list, max_length=100)
    startDate: date


@app.post("/api/v1/timetable/import-portal")
async def timetable_import_portal(payload: PortalTimetableImport, db: AsyncSession = Depends(get_db)):
    # Reuse the printed timetable parser and importer; only structured data reaches this endpoint.
    try:
        if payload.week or payload.startDate.weekday() != 0:
            raise ValueError("请选择全部周次及学期首周周一")
        rows = [[f"学年学期：{payload.term}"], [], []]
        for entry in payload.entries:
            fields = [entry.name, entry.classLabel, entry.teacher, entry.classroom]
            if any(value and ("\n" in value or "\r" in value) for value in fields):
                raise ValueError("课程字段包含无效换行")
            if entry.endPeriod < entry.startPeriod or any(w < 1 or w > 60 for w in entry.weeks):
                raise ValueError("课程节次或周次无效")
            parts = [entry.name, *([entry.classLabel] if entry.classLabel else []),
                     *([entry.teacher] if entry.teacher else []),
                     ",".join(map(str, sorted(set(entry.weeks)))) + "周",
                     *([entry.classroom] if entry.classroom else []),
                     f"[{entry.startPeriod}-{entry.endPeriod}]节"]
            row = [""] * 8
            row[entry.weekday] = "\n".join(parts)
            rows.append(row)
        if any(len(note) > 1000 or ";" in note or "；" in note for note in payload.notes):
            raise ValueError("备注内容无效")
        rows.append(["备注", "；".join(payload.notes)])
        term_id, courses, notes = parse_printed_timetable_document(rows)
        await ensure_period_times(db)
        term = await ensure_local_term(db, term_id)
        if term.start_date and term.start_date != payload.startDate:
            raise ValueError("所选首周日期与已有学期配置不一致")
        term.start_date = payload.startDate
        imported, generated = await import_printed_timetable(db, term_id, courses, notes)
    except (ImportParseError, ValueError) as exc:
        await db.rollback()
        raise HTTPException(422, str(exc))
    return response({"term_id": term_id, "courses_imported": imported,
                     "sessions_generated": generated, "ignored_notes": False})


@app.post("/api/v1/timetable/import-file")
async def timetable_import_file(request: Request, file: UploadFile, term_id: str | None = None, db: AsyncSession = Depends(get_db)):
    if not (file.filename or "").lower().endswith(".xls"):
        raise HTTPException(422, "请选择教务系统打印导出的 .xls 课表文件")
    content = await file.read(2_000_001)
    if len(content) > 2_000_000:
        raise HTTPException(422, "课表文件不能超过 2 MB")
    try:
        source_term_id, raw_courses, notes = parse_printed_timetable_xls_document(content)
        form_terms = (await request.form()).getlist("term_id")
        selected_terms = request.query_params.getlist("term_id") + form_terms
        if any(not isinstance(value, str) or value != source_term_id for value in selected_terms):
            raise ValueError("所选学期与课表文件内部学期不一致，请核对后重试")
        courses_imported, sessions_generated = await import_printed_timetable(db, source_term_id, raw_courses, notes)
    except (ImportParseError, ValueError) as exc:
        raise HTTPException(422, str(exc))
    return response({"term_id": source_term_id, "courses_imported": courses_imported, "sessions_generated": sessions_generated, "notes_imported": len(notes), "ignored_notes": False})

@app.get("/api/v1/timetable/notes")
async def timetable_notes(term_id: int, db: AsyncSession = Depends(get_db)):
    rows = (await db.scalars(select(TimetableNote).where(TimetableNote.term_id == term_id).order_by(TimetableNote.id))).all()
    return response([{"id": row.id, "term_id": row.term_id, "raw_text": row.raw_text} for row in rows])

@app.get("/api/v1/timetable/imported-rules")
async def timetable_imported_rules(term_id: int, db: AsyncSession = Depends(get_db)):
    rows = (await db.execute(select(Course, CourseRule).join(CourseRule, CourseRule.course_id == Course.id)
                             .where(Course.term_id == term_id).order_by(Course.id, CourseRule.id))).all()
    return response([{"course_id": course.id, "rule_id": rule.id, "term_id": course.term_id,
                      "course_name": course.course_name, "course_code": course.course_code or None,
                      "teaching_task_id": course.teaching_task_id, "class_label": course.class_label,
                      "teacher": course.teacher, "teacher_details": json.loads(course.teacher_details) if course.teacher_details else None,
                      "classroom": course.classroom, "campus": course.campus,
                      "weekday": rule.weekday, "start_period": rule.start_period,
                      "end_period": rule.end_period, "week_expression": rule.week_expression,
                      "raw_text": rule.raw_text} for course, rule in rows])
@app.post("/api/v1/timetable/rebuild-sessions")
async def timetable_rebuild(term_id:int, db:AsyncSession=Depends(get_db)):
    try: return response({"sessions_generated":await rebuild_sessions(db,term_id)})
    except ValueError as exc: raise HTTPException(422,str(exc))
@app.get("/api/v1/grades")
async def grades(term_id:int|None=None, db:AsyncSession=Depends(get_db)):
    q=select(Grade).order_by(Grade.synced_at.desc());
    if term_id:q=q.where(Grade.term_id==term_id)
    return response([GradeOut.model_validate(x,from_attributes=True) for x in (await db.scalars(q)).all()])

@app.get("/api/v1/grades/course-associations")
async def grade_course_associations(term_id: int | None = Query(default=None, ge=1), db: AsyncSession = Depends(get_db)):
    return response(await grade_associations(db, term_id))

@app.delete("/api/v1/grades")
async def delete_grades_for_term(term_id: int, db: AsyncSession = Depends(get_db)):
    """只清空指定学期的成绩；学期本身和其它学期的数据均保留。"""
    term = await db.get(AcademicTerm, term_id)
    if term is None:
        raise HTTPException(404, "学期不存在")
    grades_result = await db.execute(delete(Grade).where(Grade.term_id == term_id))
    analyses_result = await db.execute(delete(GradeAiAnalysis).where(GradeAiAnalysis.term_id == term_id))
    await db.commit()
    return response({
        "term_id": term_id,
        "grades_deleted": int(grades_result.rowcount or 0),
        "analyses_deleted": int(analyses_result.rowcount or 0),
    })
@app.get("/api/v1/ai/settings")
async def get_ai_settings(db: AsyncSession = Depends(get_db)):
    return response(setting_out(await db.get(AiProviderSetting, 1)))
@app.put("/api/v1/ai/settings")
async def update_ai_settings(body: AiProviderSettingInput, db: AsyncSession = Depends(get_db)):
    try:
        return response(await save_ai_setting(db, body))
    except AiConfigurationError as exc:
        raise HTTPException(422, str(exc))
@app.post("/api/v1/ai/settings/test")
async def test_ai_settings(body: AiProviderSettingInput):
    try:
        return response(AiConnectionTestOut(**(await test_ai_connection(body))))
    except (AiConfigurationError, AiServiceError) as exc:
        raise HTTPException(422, str(exc))
@app.post("/api/v1/ai/settings/models")
async def ai_model_list(body: AiModelLookupInput):
    try:
        return response(AiModelListOut(models=await list_available_models(body)))
    except (AiConfigurationError, AiServiceError) as exc:
        raise HTTPException(422, str(exc))
@app.post("/api/v1/ai/settings/models/refresh")
async def refresh_ai_model_list(db: AsyncSession = Depends(get_db)):
    try:
        return response(await refresh_saved_models(db))
    except (AiConfigurationError, AiServiceError) as exc:
        raise HTTPException(422, str(exc))
@app.post("/api/v1/ai/settings/migrate-apikey-fan")
async def migrate_apikey_fan_setting(db: AsyncSession = Depends(get_db)):
    try:
        return response(await migrate_legacy_apikey_fun_setting(db))
    except (AiConfigurationError, AiServiceError) as exc:
        raise HTTPException(422, str(exc))
@app.patch("/api/v1/ai/settings/model")
async def select_ai_model(body: AiModelSelectionInput, db: AsyncSession = Depends(get_db)):
    try:
        return response(await select_saved_model(db, body))
    except AiConfigurationError as exc:
        raise HTTPException(422, str(exc))
@app.delete("/api/v1/ai/settings")
async def clear_ai_settings(db: AsyncSession = Depends(get_db)):
    await delete_ai_setting(db)
    return response({"deleted": True})
@app.post("/api/v1/grades/ai-analysis")
async def grade_ai_analysis(term_id: int, force_refresh: bool = False, db: AsyncSession = Depends(get_db)):
    try:
        return response(await synchronous_analysis(db, owner=get_settings().admin_username,
                                                   term_id=term_id, force_refresh=force_refresh))
    except AiConfigurationError as exc:
        raise HTTPException(422, str(exc))
    except AiServiceError as exc:
        raise HTTPException(422, str(exc))


@app.post("/api/v1/grades/ai-analysis/jobs", status_code=202)
async def create_grade_ai_analysis_job(
    request: Request,
    term_id: int,
    force_refresh: bool = False,
    idempotency_key: str | None = None,
    db: AsyncSession = Depends(get_db),
):
    """Persist work before a worker contacts the provider; safe to retry."""
    try:
        job = await create_or_reuse_job(
            db,
            owner=get_settings().admin_username,
            term_id=term_id,
            force_refresh=force_refresh,
            idempotency_key=idempotency_key or request.headers.get("Idempotency-Key"),
        )
        return response(job)
    except AiJobConflictError as exc:
        raise HTTPException(409, str(exc))
    except (AiConfigurationError, AiServiceError, AiJobError) as exc:
        raise HTTPException(422, str(exc))


@app.get("/api/v1/grades/ai-analysis/jobs/{job_id}")
async def grade_ai_analysis_job_status(job_id: str, db: AsyncSession = Depends(get_db)):
    try:
        return response(await get_job(db, owner=get_settings().admin_username, job_id=job_id))
    except AiJobError as exc:
        raise HTTPException(404, str(exc))


@app.post("/api/v1/grades/ai-analysis/jobs/{job_id}/cancel")
async def cancel_grade_ai_analysis_job(job_id: str, db: AsyncSession = Depends(get_db)):
    try:
        return response(await cancel_job(db, owner=get_settings().admin_username, job_id=job_id))
    except AiJobError as exc:
        raise HTTPException(404, str(exc))

@app.get("/api/v1/grades/ai-analyses")
async def grade_ai_analysis_history(term_id: int | None = None, db: AsyncSession = Depends(get_db)):
    return response(await list_grade_ai_analyses(db, term_id))

@app.delete("/api/v1/grades/ai-analyses")
async def clear_grade_ai_analysis_history(term_id: int | None = None, db: AsyncSession = Depends(get_db)):
    try:
        return response({"deleted": await clear_grade_ai_analyses(db, term_id)})
    except AiHistoryBusyError as exc:
        raise HTTPException(409, str(exc))
@app.post("/api/v1/grades/import-file")
async def grades_import_preview(file: UploadFile, term_id: str | None = None, db: AsyncSession = Depends(get_db)):
    filename = file.filename or ""
    if not filename.lower().endswith((".xls", ".html", ".htm")):
        raise HTTPException(422, "请选择教务系统导出的 .xls 成绩文件或保存的 .html 成绩表")
    content = await file.read(2_000_001)
    if len(content) > 2_000_000:
        raise HTTPException(422, "成绩文件不能超过 2 MB")
    try:
        source_term_id, raw_grades = parse_grade_file(content, filename, term_id)
    except ImportParseError as exc:
        raise HTTPException(422, str(exc))
    items = [GradeImportItem(**raw.__dict__) for raw in raw_grades]
    try:
        counts, token, _ = await plan_grade_import(db, source_term_id, raw_grades)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    return response(GradeImportPreviewOut(source_term_id=source_term_id, grades=items,
                                         reconciliation=counts, snapshot_token=token))

@app.post("/api/v1/grades/import-confirm")
async def grades_import_confirm(body: GradeImportConfirmInput, db: AsyncSession = Depends(get_db)):
    raw_grades = [RawGrade(**item.model_dump()) for item in body.grades]
    try:
        term, count = await import_grades(db, body.source_term_id, raw_grades, body.snapshot_token)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    return response({"term_id": term.id, "source_term_id": term.source_term_id, "grades_imported": count})
@app.get("/api/v1/grades/summary")
async def grade_summary(term_id:int|None=None, db:AsyncSession=Depends(get_db)):
    query=select(Grade)
    if term_id: query=query.where(Grade.term_id==term_id)
    import math
    rows = (await db.scalars(query)).all()
    def number(value):
        try:
            result = float(value)
            return result if math.isfinite(result) else None
        except (ValueError, TypeError):
            return None
    def failed(value):
        numeric = number(value)
        return value in {"不及格", "缺考", "不通过"} or (numeric is not None and numeric < 60)
    numeric = [value for row in rows if (value := number(row.score)) is not None]
    gpa_rows = [row for row in rows if row.grade_point is not None and row.credits is not None]
    denominator = sum(row.credits for row in gpa_rows)
    gpa = sum(row.grade_point * row.credits for row in gpa_rows) / denominator if denominator else None
    return response({"total_courses": len(rows), "total_credits": sum(row.credits or 0 for row in rows),
        "earned_credits": sum(row.credits or 0 for row in rows if row.score and not failed(row.score)),
        "failed_courses": sum(1 for row in rows if failed(row.score)),
        "average_score": sum(numeric) / len(numeric) if numeric else None,
        "gpa": gpa, "gpa_note": "基于已获取课程数据的估算值" if gpa is not None else None})
