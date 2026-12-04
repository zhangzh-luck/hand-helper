from __future__ import annotations
from datetime import date, datetime
from sqlalchemy import Boolean, Date, DateTime, Float, ForeignKey, Index, Integer, String, Text, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column
from app.db import Base

class TimestampMixin:
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)

class AppProfile(TimestampMixin, Base):
    __tablename__ = "app_profiles"
    id: Mapped[int] = mapped_column(primary_key=True)
    display_name: Mapped[str] = mapped_column(String(64), default="用户")
    avatar_data_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    timetable_background_data_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    home_wallpaper_data_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    analysis_wallpaper_data_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    settings_wallpaper_data_url: Mapped[str | None] = mapped_column(Text, nullable=True)

class AppSession(Base):
    """Server-side session metadata; only an HMAC of the browser secret is stored."""
    __tablename__ = "app_sessions"
    id: Mapped[int] = mapped_column(primary_key=True)
    session_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)


class PasskeyOwner(Base):
    """Stable opaque WebAuthn user handle for this single-owner application."""
    __tablename__ = "passkey_owner"
    id: Mapped[int] = mapped_column(primary_key=True, default=1)
    user_handle: Mapped[str] = mapped_column(String(128), unique=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)


class PasskeyCredential(Base):
    __tablename__ = "passkey_credentials"
    id: Mapped[int] = mapped_column(primary_key=True)
    credential_id: Mapped[str] = mapped_column(String(1024), unique=True, index=True)
    public_key: Mapped[str] = mapped_column(Text)
    sign_count: Mapped[int] = mapped_column(Integer, default=0)
    transports_json: Mapped[str] = mapped_column(Text, default="[]")
    device_type: Mapped[str] = mapped_column(String(32), default="single_device")
    backed_up: Mapped[bool] = mapped_column(Boolean, default=False)
    label: Mapped[str] = mapped_column(String(64), default="此设备")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    last_used_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)


class PasskeyChallenge(Base):
    __tablename__ = "passkey_challenges"
    challenge_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    ceremony: Mapped[str] = mapped_column(String(32), index=True)
    challenge: Mapped[str] = mapped_column(String(128))
    expires_at: Mapped[datetime] = mapped_column(DateTime, index=True)
    consumed_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)

class AcademicTerm(TimestampMixin, Base):
    __tablename__ = "academic_terms"
    id: Mapped[int] = mapped_column(primary_key=True)
    source_term_id: Mapped[str] = mapped_column(String(128), unique=True)
    academic_year: Mapped[str] = mapped_column(String(32))
    term_number: Mapped[str] = mapped_column(String(32))
    display_name: Mapped[str] = mapped_column(String(128))
    start_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    end_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    is_current: Mapped[bool] = mapped_column(Boolean, default=False)

class PeriodTime(TimestampMixin, Base):
    __tablename__ = "period_times"
    id: Mapped[int] = mapped_column(primary_key=True)
    period_number: Mapped[int] = mapped_column(Integer, unique=True)
    start_time: Mapped[str] = mapped_column(String(8))
    end_time: Mapped[str] = mapped_column(String(8))

class Course(TimestampMixin, Base):
    __tablename__ = "courses"
    id: Mapped[int] = mapped_column(primary_key=True)
    source_course_id: Mapped[str] = mapped_column(String(128), unique=True)
    course_code: Mapped[str] = mapped_column(String(64))
    course_name: Mapped[str] = mapped_column(String(255))
    teacher: Mapped[str | None] = mapped_column(String(255), nullable=True)
    credits: Mapped[float | None] = mapped_column(Float, nullable=True)
    classroom: Mapped[str | None] = mapped_column(String(255), nullable=True)
    campus: Mapped[str | None] = mapped_column(String(255), nullable=True)
    term_id: Mapped[int] = mapped_column(ForeignKey("academic_terms.id"))
    class_label: Mapped[str | None] = mapped_column(String(255), nullable=True)
    teaching_task_id: Mapped[str | None] = mapped_column(String(255), nullable=True)
    teacher_details: Mapped[str | None] = mapped_column(Text, nullable=True)


class TimetableNote(TimestampMixin, Base):
    __tablename__ = "timetable_notes"
    id: Mapped[int] = mapped_column(primary_key=True)
    term_id: Mapped[int] = mapped_column(ForeignKey("academic_terms.id"), index=True)
    source_note_id: Mapped[str] = mapped_column(String(128), unique=True)
    raw_text: Mapped[str] = mapped_column(Text)

class CourseRule(TimestampMixin, Base):
    __tablename__ = "course_rules"
    id: Mapped[int] = mapped_column(primary_key=True)
    course_id: Mapped[int] = mapped_column(ForeignKey("courses.id"))
    weekday: Mapped[int] = mapped_column(Integer)
    start_period: Mapped[int | None] = mapped_column(Integer, nullable=True)
    end_period: Mapped[int | None] = mapped_column(Integer, nullable=True)
    start_time: Mapped[str] = mapped_column(String(8))
    end_time: Mapped[str] = mapped_column(String(8))
    week_expression: Mapped[str] = mapped_column(String(255))
    raw_text: Mapped[str | None] = mapped_column(Text, nullable=True)

class CourseSession(TimestampMixin, Base):
    __tablename__ = "course_sessions"
    __table_args__ = (UniqueConstraint("course_id", "session_date", "start_datetime"),)
    id: Mapped[int] = mapped_column(primary_key=True)
    course_id: Mapped[int] = mapped_column(ForeignKey("courses.id"))
    session_date: Mapped[date] = mapped_column(Date, index=True)
    start_datetime: Mapped[datetime] = mapped_column(DateTime, index=True)
    end_datetime: Mapped[datetime] = mapped_column(DateTime)
    classroom: Mapped[str | None] = mapped_column(String(255), nullable=True)
    teacher: Mapped[str | None] = mapped_column(String(255), nullable=True)
    status: Mapped[str] = mapped_column(String(32), default="NORMAL")
    source_hash: Mapped[str] = mapped_column(String(64))

class CustomSchedule(TimestampMixin, Base):
    """用户自行添加的日程；与教务课程数据完全隔离。"""
    __tablename__ = "custom_schedules"
    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(200))
    scheduled_date: Mapped[date] = mapped_column(Date, index=True)
    scheduled_time: Mapped[str] = mapped_column(String(5))

class ManualCourse(TimestampMixin, Base):
    """用户手动维护的课程；不会被打印课表文件导入覆盖。"""
    __tablename__ = "manual_courses"
    __table_args__ = (UniqueConstraint("term_id", "course_name", "weekday", "start_period", "end_period", "week_expression", name="uq_manual_course_rule"),)
    id: Mapped[int] = mapped_column(primary_key=True)
    term_id: Mapped[int] = mapped_column(ForeignKey("academic_terms.id", ondelete="CASCADE"), index=True)
    course_name: Mapped[str] = mapped_column(String(255))
    teacher: Mapped[str | None] = mapped_column(String(255), nullable=True)
    classroom: Mapped[str | None] = mapped_column(String(255), nullable=True)
    weekday: Mapped[int] = mapped_column(Integer)
    start_period: Mapped[int] = mapped_column(Integer)
    end_period: Mapped[int] = mapped_column(Integer)
    week_expression: Mapped[str] = mapped_column(String(255))

class Grade(TimestampMixin, Base):
    __tablename__ = "grades"
    id: Mapped[int] = mapped_column(primary_key=True)
    source_grade_id: Mapped[str] = mapped_column(String(128), unique=True)
    term_id: Mapped[int] = mapped_column(ForeignKey("academic_terms.id"))
    course_code: Mapped[str] = mapped_column(String(64))
    course_name: Mapped[str] = mapped_column(String(255))
    course_type: Mapped[str | None] = mapped_column(String(128), nullable=True)
    credits: Mapped[float | None] = mapped_column(Float, nullable=True)
    score: Mapped[str | None] = mapped_column(String(64), nullable=True)
    final_exam_score: Mapped[str | None] = mapped_column(String(64), nullable=True)
    usual_score: Mapped[str | None] = mapped_column(String(64), nullable=True)
    grade_point: Mapped[float | None] = mapped_column(Float, nullable=True)
    weighted_grade_point: Mapped[float | None] = mapped_column(Float, nullable=True)
    exam_type: Mapped[str | None] = mapped_column(String(64), nullable=True)
    makeup_flag: Mapped[bool] = mapped_column(Boolean, default=False)
    retake_flag: Mapped[bool] = mapped_column(Boolean, default=False)
    original_term: Mapped[str | None] = mapped_column(String(64), nullable=True)
    retake_term: Mapped[str | None] = mapped_column(String(64), nullable=True)
    course_attribute: Mapped[str | None] = mapped_column(String(255), nullable=True)
    elective_category: Mapped[str | None] = mapped_column(String(255), nullable=True)
    planned_course: Mapped[str | None] = mapped_column(String(64), nullable=True)
    skill_score: Mapped[str | None] = mapped_column(String(64), nullable=True)
    midterm_score: Mapped[str | None] = mapped_column(String(64), nullable=True)
    validity: Mapped[str | None] = mapped_column(String(64), nullable=True)
    grade_label: Mapped[str | None] = mapped_column(String(128), nullable=True)
    cj0708id: Mapped[str | None] = mapped_column(String(255), nullable=True)
    jx0404id: Mapped[str | None] = mapped_column(String(255), nullable=True)
    source_hash: Mapped[str] = mapped_column(String(64))
    source_updated_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    synced_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)


class AiProviderSetting(TimestampMixin, Base):
    """单用户模型配置。API Key 只以 Fernet 密文保存，永不返回给客户端。"""
    __tablename__ = "ai_provider_settings"
    id: Mapped[int] = mapped_column(primary_key=True, default=1)
    provider: Mapped[str] = mapped_column(String(64))
    base_url: Mapped[str] = mapped_column(String(512))
    model: Mapped[str] = mapped_column(String(128))
    encrypted_api_key: Mapped[str] = mapped_column(Text)
    api_key_hint: Mapped[str] = mapped_column(String(24))
    # Model IDs are not credentials. Persisting the last verified list lets the
    # UI switch models without asking the user to re-enter an API key.
    available_models_json: Mapped[str] = mapped_column(Text, default="[]")
    models_synced_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    is_enabled: Mapped[bool] = mapped_column(Boolean, default=True)


class GradeAiAnalysis(Base):
    """按学期和成绩快照缓存的分析结果，不保存原始上传文件。"""
    __tablename__ = "grade_ai_analyses"
    __table_args__ = (
        UniqueConstraint(
            "term_id",
            "input_hash",
            "configuration_hash",
            name="uq_grade_ai_analysis_snapshot_config",
        ),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    term_id: Mapped[int] = mapped_column(ForeignKey("academic_terms.id", ondelete="CASCADE"), index=True)
    input_hash: Mapped[str] = mapped_column(String(64), index=True)
    provider: Mapped[str] = mapped_column(String(64))
    model: Mapped[str] = mapped_column(String(128))
    # A provider/model label alone is not enough to safely reuse a result: the
    # same model can point at a different endpoint after a settings change.
    configuration_hash: Mapped[str] = mapped_column(String(64), default="")
    content: Mapped[str] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)


class GradeAiJob(TimestampMixin, Base):
    """Durable, single-owner AI generation work item.

    The job deliberately stores only a snapshot hash and provider metadata.  Grades,
    prompts, and decrypted provider credentials remain outside this table.
    """
    __tablename__ = "grade_ai_jobs"
    __table_args__ = (
        UniqueConstraint("owner", "idempotency_key", name="uq_grade_ai_job_owner_idempotency"),
        Index(
            "uq_grade_ai_job_active_snapshot",
            "owner",
            "term_id",
            "input_hash",
            "provider",
            "model",
            "configuration_hash",
            unique=True,
            sqlite_where=text("status IN ('queued', 'running')"),
        ),
        Index("ix_grade_ai_jobs_owner_created", "owner", "created_at"),
        Index("ix_grade_ai_jobs_status_created", "status", "created_at"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    job_id: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    owner: Mapped[str] = mapped_column(String(128), index=True)
    term_id: Mapped[int] = mapped_column(ForeignKey("academic_terms.id", ondelete="CASCADE"), index=True)
    input_hash: Mapped[str] = mapped_column(String(64), index=True)
    provider: Mapped[str] = mapped_column(String(64))
    model: Mapped[str] = mapped_column(String(128))
    configuration_hash: Mapped[str] = mapped_column(String(64))
    idempotency_key: Mapped[str] = mapped_column(String(128), index=True)
    status: Mapped[str] = mapped_column(String(16), index=True, default="queued")
    attempt: Mapped[int] = mapped_column(Integer, default=0)
    lease_owner: Mapped[str | None] = mapped_column(String(128), nullable=True)
    # A fresh token on every claim fences a late worker even if a process name
    # is reused after a restart.
    lease_token: Mapped[str | None] = mapped_column(String(64), nullable=True)
    lease_expires_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True, index=True)
    started_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    finished_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    error_code: Mapped[str | None] = mapped_column(String(64), nullable=True)
    error_message: Mapped[str | None] = mapped_column(String(512), nullable=True)
    analysis_id: Mapped[int | None] = mapped_column(ForeignKey("grade_ai_analyses.id", ondelete="SET NULL"), nullable=True)

class SyncJob(TimestampMixin, Base):
    __tablename__ = "sync_jobs"
    id: Mapped[int] = mapped_column(primary_key=True)
    job_type: Mapped[str] = mapped_column(String(64))
    status: Mapped[str] = mapped_column(String(32))
    started_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    finished_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    error_code: Mapped[str | None] = mapped_column(String(64), nullable=True)
    error_message: Mapped[str | None] = mapped_column(Text, nullable=True)
    result_summary: Mapped[str | None] = mapped_column(Text, nullable=True)
