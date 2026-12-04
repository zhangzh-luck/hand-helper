"""Isolated timetable imports: preserve old IDs, manual courses and notes."""
import asyncio
from dataclasses import replace
from datetime import date
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
import pytest

from app.importers.academic_files import parse_printed_timetable_document


def test_legacy_upsert_repeat_and_manual_course_survive(tmp_path, monkeypatch):
    from argon2 import PasswordHasher
    monkeypatch.setenv("ADMIN_USERNAME", "test")
    monkeypatch.setenv("ADMIN_PASSWORD_HASH", PasswordHasher().hash("test-password"))
    monkeypatch.setenv("SESSION_SECRET", "test-only-secret-at-least-32-bytes")
    monkeypatch.setenv("DATABASE_URL", f"sqlite+aiosqlite:///{(tmp_path / 'unused.sqlite').as_posix()}")
    from app.db import Base
    from app.db_models import AcademicTerm, Course, CourseRule, CourseSession, ManualCourse, TimetableNote
    from app.services import import_printed_timetable
    rows = [["脱敏课表"], ["学年学期：2024-2025-1"], ["时间", "星期一"],
            ["上午", "脱敏课程\n(班01)\n教师甲(讲师)\n1-2[周]\n教室A\n[01-02]节"],
            ["备注：", "备注：脱敏课程设计 教师甲 1-2周;"]]
    term, courses, notes = parse_printed_timetable_document(rows)

    async def run():
        engine = create_async_engine(f"sqlite+aiosqlite:///{(tmp_path / 'courses.sqlite').as_posix()}")
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        factory = async_sessionmaker(engine, expire_on_commit=False)
        async with factory() as db:
            db.add(AcademicTerm(id=1, source_term_id=term, academic_year="2024-2025", term_number="1",
                                display_name=term, is_current=False, start_date=date(2024, 9, 2)))
            old = Course(id=1, term_id=1, source_course_id=courses[0].legacy_source_id, course_code="",
                         course_name="脱敏课程", teacher="教师甲(讲师)", classroom="教室A")
            db.add(old)
            await db.flush()
            db.add(CourseRule(id=1, course_id=1, weekday=1, start_period=1, end_period=2,
                              start_time="08:30", end_time="10:05", week_expression="1-2周", raw_text=courses[0].raw_text))
            db.add(ManualCourse(id=1, term_id=1, course_name="手动", weekday=2, start_period=1,
                                end_period=2, week_expression="1-2周"))
            await db.commit()
            await import_printed_timetable(db, term, courses, notes)
            before = list((await db.scalars(select(CourseSession.id).order_by(CourseSession.id))).all())
            await import_printed_timetable(db, term, list(reversed(courses)), notes)
            after = list((await db.scalars(select(CourseSession.id).order_by(CourseSession.id))).all())
            assert before == after and len(after) == 2
            assert (await db.get(Course, 1)).class_label == "(班01)"
            assert len((await db.scalars(select(Course))).all()) == 1
            assert len((await db.scalars(select(TimetableNote))).all()) == 1
            assert (await db.get(ManualCourse, 1)).course_name == "手动"
            conflicting = replace(courses[0], source_course_id="ambiguous-synthetic", legacy_source_id=None,
                                  teacher="另一位教师(讲师)")
            with pytest.raises(ValueError, match="可能重复"):
                await import_printed_timetable(db, term, [conflicting], notes)
            assert len((await db.scalars(select(Course))).all()) == 1
            assert len((await db.scalars(select(TimetableNote))).all()) == 1
        await engine.dispose()
    asyncio.run(run())
