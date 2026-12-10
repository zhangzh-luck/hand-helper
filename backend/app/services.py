from __future__ import annotations

import hashlib
import hmac
import json
from datetime import date, datetime, timedelta

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from app.db_models import AcademicTerm, Course, CourseRule, CourseSession, Grade, PeriodTime, TimetableNote
from app.config import get_settings
from app.importers.academic_files import RawCourse, RawGrade, RawTimetableNote, parse_week_expression, validate_term_id

CONFIRMED_TERM_START_DATES = {"2026-2027-1": date(2026, 9, 7), "2026-2027-2": date(2027, 3, 1)}
CONFIRMED_PERIOD_TIMES = {
    1: ("08:30", "09:15"), 2: ("09:20", "10:05"), 3: ("10:25", "11:10"), 4: ("11:15", "12:00"),
    5: ("13:40", "14:25"), 6: ("14:30", "15:15"), 7: ("15:30", "16:15"), 8: ("16:30", "17:15"),
    9: ("17:20", "18:05"), 10: ("18:20", "19:05"), 11: ("19:10", "19:55"), 12: ("20:00", "20:45"), 13: ("20:50", "21:35"),
}


def stable_hash(*values: object) -> str:
    return hashlib.sha256("|".join(str(value) for value in values).encode()).hexdigest()


async def ensure_period_times(db: AsyncSession) -> None:
    if await db.scalar(select(PeriodTime.id).limit(1)):
        return
    db.add_all([PeriodTime(period_number=number, start_time=value[0], end_time=value[1]) for number, value in CONFIRMED_PERIOD_TIMES.items()])
    await db.commit()


async def period_times(db: AsyncSession) -> list[PeriodTime]:
    await ensure_period_times(db)
    return list((await db.scalars(select(PeriodTime).order_by(PeriodTime.period_number))).all())


async def ensure_local_term(db: AsyncSession, source_term_id: str) -> AcademicTerm:
    source_term_id = validate_term_id(source_term_id)
    term = await db.scalar(select(AcademicTerm).where(AcademicTerm.source_term_id == source_term_id))
    if term:
        return term
    year, term_number = source_term_id.rsplit("-", 1)
    term = AcademicTerm(source_term_id=source_term_id, academic_year=year, term_number=term_number, display_name=source_term_id, start_date=CONFIRMED_TERM_START_DATES.get(source_term_id), end_date=None, is_current=False)
    db.add(term)
    await db.flush()
    return term


async def set_term_start_date(db: AsyncSession, term_id: int, start_date: date) -> int:
    if start_date.weekday() != 0:
        raise ValueError("学期第一周日期必须是星期一")
    term = await db.get(AcademicTerm, term_id)
    if not term:
        raise ValueError("学期不存在")
    term.start_date = start_date
    await db.commit()
    return await rebuild_sessions(db, term_id)


async def set_period_time(db: AsyncSession, period_number: int, start_time: str, end_time: str) -> int:
    if period_number < 1:
        raise ValueError("节次编号必须大于 0")
    await ensure_period_times(db)
    row = await db.scalar(select(PeriodTime).where(PeriodTime.period_number == period_number))
    if not row:
        raise ValueError("该节次不存在")
    row.start_time, row.end_time = start_time, end_time
    rules = (await db.scalars(select(CourseRule).where((CourseRule.start_period == period_number) | (CourseRule.end_period == period_number)))).all()
    for rule in rules:
        if rule.start_period == period_number:
            rule.start_time = start_time
        if rule.end_period == period_number:
            rule.end_time = end_time
    await db.commit()
    count = 0
    for term in (await db.scalars(select(AcademicTerm).where(AcademicTerm.start_date.is_not(None)))).all():
        count += await rebuild_sessions(db, term.id)
    return count


def teacher_parts(value: str | None) -> str | None:
    if not value:
        return None
    import re
    items = []
    for raw in re.split(r"[,，、]", value):
        raw = raw.strip()
        if raw:
            match = re.fullmatch(r"(.+)[(（]([^()（）]+)[)）]", raw)
            items.append({"name": match.group(1).strip() if match else None,
                          "title": match.group(2).strip() if match else None, "raw": raw})
    return json.dumps(items, ensure_ascii=False) if items else None


async def import_printed_timetable(db: AsyncSession, source_term_id: str, raw_courses: list[RawCourse], notes: list[RawTimetableNote] | None = None) -> tuple[int, int]:
    """导入用户上传的打印课表快照，完全不访问教务系统。"""
    await ensure_period_times(db)
    term = await ensure_local_term(db, source_term_id)
    times = {item.period_number: item for item in (await db.scalars(select(PeriodTime))).all()}
    try:
        existing = list((await db.scalars(select(Course).where(Course.term_id == term.id))).all())
        rules = list((await db.scalars(select(CourseRule).where(CourseRule.course_id.in_([x.id for x in existing])))).all()) if existing else []
        by_source = {course.source_course_id: course for course in existing}
        for raw in raw_courses:
            if raw.start_period not in times or raw.end_period not in times:
                raise ValueError(f"未配置第 {raw.start_period}-{raw.end_period} 节时间")
            course = by_source.get(raw.source_course_id)
            legacy = by_source.get(raw.legacy_source_id) if raw.legacy_source_id else None
            if course is None and legacy is not None:
                matches = [rule for rule in rules if rule.course_id == legacy.id and rule.weekday == raw.weekday and rule.start_period == raw.start_period and rule.end_period == raw.end_period and rule.week_expression == raw.week_expression]
                if len(matches) != 1 or (legacy.course_name, legacy.teacher, legacy.classroom) != (raw.course_name, raw.teacher, raw.classroom):
                    raise ValueError("旧课表记录存在身份歧义，请核对原文件")
                course = legacy
                course.source_course_id = raw.source_course_id
            if course is None:
                # Excel and the portal may spell the same set of weeks differently.
                # Match a complete rule and all available course metadata, not just
                # the course name, so distinct arrangements remain distinct.
                candidates = [c for rule in rules for c in existing
                              if c.id == rule.course_id and c.course_name == raw.course_name
                              and rule.weekday == raw.weekday and rule.start_period == raw.start_period
                              and rule.end_period == raw.end_period
                              and parse_week_expression(rule.week_expression) == parse_week_expression(raw.week_expression)]
                if candidates:
                    exact = [c for c in candidates if (c.teacher, c.classroom, c.class_label) ==
                             (raw.teacher, raw.classroom, raw.class_label)]
                    if len(candidates) != 1 or len(exact) != 1:
                        raise ValueError("课表存在可能重复的历史排课，请先核对")
                    course = exact[0]
            if course is None:
                course = Course(source_course_id=raw.source_course_id, course_code=raw.course_code, course_name=raw.course_name, teacher=raw.teacher, credits=raw.credits, classroom=raw.classroom, campus=raw.campus, term_id=term.id)
                db.add(course)
                await db.flush()
                rule = CourseRule(course_id=course.id, weekday=raw.weekday, start_period=raw.start_period, end_period=raw.end_period, start_time=times[raw.start_period].start_time, end_time=times[raw.end_period].end_time, week_expression=raw.week_expression, raw_text=raw.raw_text)
                db.add(rule)
                rules.append(rule)
                existing.append(course)
            course.class_label = raw.class_label
            course.teacher_details = teacher_parts(raw.teacher)
            by_source[raw.source_course_id] = course
        for note in notes or []:
            if not await db.scalar(select(TimetableNote.id).where(TimetableNote.source_note_id == note.source_note_id)):
                db.add(TimetableNote(term_id=term.id, source_note_id=note.source_note_id, raw_text=note.raw_text))
        count = await rebuild_sessions(db, term.id, commit=False) if term.start_date else 0
        await db.commit()
        return len(raw_courses), count
    except Exception:
        await db.rollback()
        raise


async def rebuild_sessions(db: AsyncSession, term_id: int, *, commit: bool = True) -> int:
    term = await db.get(AcademicTerm, term_id)
    if not term or not term.start_date:
        raise ValueError("尚未配置学期第一周周一，无法生成课程日期")
    courses = list((await db.scalars(select(Course).where(Course.term_id == term_id))).all())
    course_ids = [course.id for course in courses]
    existing = list((await db.scalars(select(CourseSession).where(CourseSession.course_id.in_(course_ids)))).all()) if course_ids else []
    by_key = {(row.course_id, row.session_date, row.start_datetime): row for row in existing}
    expected_keys = set()
    count = 0
    for course in courses:
        for rule in (await db.scalars(select(CourseRule).where(CourseRule.course_id == course.id))).all():
            for week in parse_week_expression(rule.week_expression):
                day = term.start_date + timedelta(days=(week - 1) * 7 + rule.weekday - 1)
                start = datetime.combine(day, datetime.strptime(rule.start_time, "%H:%M").time())
                end = datetime.combine(day, datetime.strptime(rule.end_time, "%H:%M").time())
                key = (course.id, day, start)
                expected_keys.add(key)
                if key not in by_key:
                    row = CourseSession(course_id=course.id, session_date=day, start_datetime=start, end_datetime=end, classroom=course.classroom, teacher=course.teacher, status="NORMAL", source_hash=stable_hash(course.id, day, start, end, rule.week_expression))
                    db.add(row)
                    by_key[key] = row
                else:
                    row = by_key[key]
                    row.end_datetime = end
                    row.classroom = course.classroom
                    row.teacher = course.teacher
                    row.source_hash = stable_hash(course.id, day, start, end, rule.week_expression)
                count += 1
    if commit:
        for row in existing:
            if (row.course_id, row.session_date, row.start_datetime) not in expected_keys:
                await db.delete(row)
        await db.commit()
    return count


GRADE_OPTIONAL_FIELDS = {"original_term", "retake_term", "course_attribute", "elective_category",
                         "planned_course", "skill_score", "midterm_score", "validity", "grade_label",
                         "cj0708id", "jx0404id"}
GRADE_FIELDS = ("course_code", "course_name", "course_type", "credits", "score", "final_exam_score",
                "usual_score", "grade_point", "weighted_grade_point", "exam_type", "makeup_flag",
                "retake_flag", *sorted(GRADE_OPTIONAL_FIELDS))


def grade_changed(row: Grade, raw: RawGrade) -> bool:
    return any(not (key in GRADE_OPTIONAL_FIELDS and getattr(raw, key) is None)
               and getattr(row, key) != getattr(raw, key) for key in GRADE_FIELDS)


async def plan_grade_import(db: AsyncSession, source_term_id: str, raw_grades: list[RawGrade]):
    term = await db.scalar(select(AcademicTerm).where(AcademicTerm.source_term_id == source_term_id))
    existing = list((await db.scalars(select(Grade).where(Grade.term_id == term.id))).all()) if term else []
    token_data = [(row.id, row.source_grade_id, row.source_hash, str(row.updated_at),
                   [getattr(row, name) for name in GRADE_FIELDS]) for row in existing]
    payload = [{key: value for key, value in vars(raw).items() if key != "raw_text"} for raw in raw_grades]
    counts = {name: 0 for name in ("added", "updated", "backfilled", "unchanged", "ambiguous", "possible_duplicates", "unaffected")}
    identities = [hashlib.sha256(f"cj0708id|{source_term_id}|{r.cj0708id}".encode()).hexdigest()
                  if r.cj0708id else r.source_grade_id for r in raw_grades]
    if len(set(identities)) != len(identities):
        raise ValueError("成绩来源标识冲突，无法安全导入")
    by_id = {row.source_grade_id: row for row in existing}
    matches = []
    used = set()
    for raw, identity in zip(raw_grades, identities, strict=True):
        row = by_id.get(identity)
        if row and raw.cj0708id and row.course_code and raw.course_code and row.course_code != raw.course_code:
            raise ValueError("成绩来源标识对应不同课程，无法安全更新")
        if row is None:
            # Old flags were derived incorrectly; compare the original fields, not those flags.
            candidates = [x for x in existing if x.cj0708id is None and x.course_code == raw.course_code
                          and x.course_name == raw.course_name and x.score == raw.score
                          and x.exam_type == raw.exam_type and x.credits == raw.credits
                          and x.grade_point == raw.grade_point and x.usual_score == raw.usual_score
                          and x.final_exam_score == raw.final_exam_score and x.course_type == raw.course_type]
            if len(candidates) == 1:
                row = candidates[0]
                counts["backfilled"] += 1
            elif len(candidates) > 1:
                counts["ambiguous"] += 1
            elif any((x.course_code and raw.course_code and x.course_code == raw.course_code)
                     or (x.course_name and x.course_name == raw.course_name) for x in existing):
                counts["possible_duplicates"] += 1
            else:
                counts["added"] += 1
        else:
            changed = grade_changed(row, raw)
            counts["updated" if changed else "unchanged"] += 1
        if row:
            if row.id in used:
                counts["ambiguous"] += 1
            used.add(row.id)
        matches.append((raw, identity, row))
    counts["unaffected"] = len(existing) - len(used)
    settings = get_settings()
    token_input = [settings.admin_username, source_term_id, sorted(token_data), payload, counts,
                   [(identity, row.id if row else None) for _, identity, row in matches]]
    token = hmac.new(settings.session_secret.encode(), json.dumps(token_input, ensure_ascii=False,
                     sort_keys=True, separators=(",", ":")).encode(), hashlib.sha256).hexdigest()
    return counts, token, matches


async def import_grades(db: AsyncSession, source_term_id: str, raw_grades: list[RawGrade], snapshot_token: str | None = None) -> tuple[AcademicTerm, int]:
    """Upsert only unambiguous identities; absent and legacy records are retained."""
    try:
        if db.bind and db.bind.dialect.name == "sqlite":
            await db.execute(text("BEGIN IMMEDIATE"))
        counts, token, matches = await plan_grade_import(db, source_term_id, raw_grades)
        if snapshot_token is not None and not hmac.compare_digest(snapshot_token, token):
            raise ValueError("成绩数据已变化，请重新预览")
        if counts["ambiguous"] or counts["possible_duplicates"]:
            raise ValueError("存在身份歧义或潜在重复成绩，请先核对，未导入任何记录")
        if snapshot_token is None and (counts["updated"] or counts["backfilled"]):
            raise ValueError("已有成绩需要更新或补全，请升级客户端并使用新版导入预览后重试")
        term = await ensure_local_term(db, source_term_id)
        now = datetime.utcnow()
        for raw, identity, row in matches:
            if row is not None and row.source_grade_id == identity and not grade_changed(row, raw):
                continue
            if row is None:
                if await db.scalar(select(Grade.id).where(Grade.source_grade_id == identity)) is not None:
                    raise ValueError("成绩来源标识与其他学期冲突")
                row = Grade(source_grade_id=identity, term_id=term.id)
                db.add(row)
            elif row.source_grade_id != identity:
                row.source_grade_id = identity
            for field in GRADE_FIELDS:
                value = getattr(raw, field)
                # Older clients omit newly added fields when confirming a preview.
                if field in GRADE_OPTIONAL_FIELDS and value is None and getattr(row, field, None) is not None:
                    continue
                setattr(row, field, value)
            row.source_hash = stable_hash(identity, raw.score, raw.grade_point)
            row.synced_at = now
        await db.commit()
        return term, len(raw_grades)
    except Exception:
        await db.rollback()
        raise
