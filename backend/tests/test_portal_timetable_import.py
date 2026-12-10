import asyncio
from datetime import date

import pytest
from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine


def test_portal_import_reuses_snapshot_service_and_rolls_back(tmp_path, monkeypatch):
    from argon2 import PasswordHasher
    monkeypatch.setenv('ADMIN_USERNAME', 'test')
    monkeypatch.setenv('ADMIN_PASSWORD_HASH', PasswordHasher().hash('test-password'))
    monkeypatch.setenv('SESSION_SECRET', 'test-only-secret-at-least-32-bytes')
    monkeypatch.setenv('DATABASE_URL', f"sqlite+aiosqlite:///{(tmp_path / 'unused.sqlite').as_posix()}")
    from app.db import Base
    from app.db_models import Course, CourseRule, TimetableNote
    from app.main import PortalTimetableImport, timetable_import_portal

    async def run():
        engine = create_async_engine(f"sqlite+aiosqlite:///{(tmp_path / 'portal.sqlite').as_posix()}")
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        factory = async_sessionmaker(engine, expire_on_commit=False)
        data = {'term': '2026-2027-1', 'week': '', 'startDate': '2026-09-07',
                'entries': [{'index': 0, 'weekday': 1, 'name': '脱敏课程',
                             'teacher': '教师甲(讲师)', 'classroom': '教室甲', 'classLabel': '(班01)',
                             'weeks': [1, 3], 'startPeriod': 1, 'endPeriod': 2}],
                'notes': ['脱敏实践 1-2周']}
        async with factory() as db:
            payload = PortalTimetableImport(**data)
            assert (await timetable_import_portal(payload, db)).data['sessions_generated'] == 2
            await timetable_import_portal(payload, db)
            assert len((await db.scalars(select(Course))).all()) == 1
            assert len((await db.scalars(select(CourseRule))).all()) == 1
            assert len((await db.scalars(select(TimetableNote))).all()) == 1
            changed = {**data, 'entries': [data['entries'][0],
                       {**data['entries'][0], 'index': 1, 'teacher': '另一教师'}]}
            with pytest.raises(HTTPException):
                await timetable_import_portal(PortalTimetableImport(**changed), db)
            assert len((await db.scalars(select(Course))).all()) == 1
            with pytest.raises(HTTPException):
                await timetable_import_portal(PortalTimetableImport(**{**data, 'week': '1'}), db)
            with pytest.raises(HTTPException):
                await timetable_import_portal(PortalTimetableImport(**{**data, 'startDate': date(2026, 9, 14)}), db)
        await engine.dispose()
    asyncio.run(run())


@pytest.mark.parametrize('portal_first', [False, True])
def test_excel_and_portal_deduplicate_equivalent_weeks(tmp_path, monkeypatch, portal_first):
    from argon2 import PasswordHasher
    monkeypatch.setenv('ADMIN_USERNAME', 'test')
    monkeypatch.setenv('ADMIN_PASSWORD_HASH', PasswordHasher().hash('test-password'))
    monkeypatch.setenv('SESSION_SECRET', 'test-only-secret-at-least-32-bytes')
    monkeypatch.setenv('DATABASE_URL', f"sqlite+aiosqlite:///{(tmp_path / 'unused.sqlite').as_posix()}")
    from app.db import Base
    from app.db_models import Course, CourseRule, CourseSession
    from app.importers.academic_files import parse_printed_timetable_document
    from app.main import PortalTimetableImport, timetable_import_portal
    from app.services import import_printed_timetable

    async def run():
        engine = create_async_engine(f"sqlite+aiosqlite:///{(tmp_path / 'dedupe.sqlite').as_posix()}")
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        factory = async_sessionmaker(engine, expire_on_commit=False)
        rows = [['学年学期：2026-2027-1'], [], [],
                ['', '脱敏课程\n(班01)\n教师甲(讲师)\n1-3周\n教室甲\n[1-2]节'],
                ['', '脱敏课程\n(班01)\n教师甲(讲师)\n1-3周\n教室甲\n[3-4]节']]
        term, courses, notes = parse_printed_timetable_document(rows)
        entries = [dict(index=i, weekday=1, name='脱敏课程', teacher='教师甲(讲师)',
                        classroom='教室甲', classLabel='(班01)', weeks=[1, 2, 3],
                        startPeriod=start, endPeriod=start + 1) for i, start in enumerate([1, 3])]
        payload = PortalTimetableImport(term=term, week='', startDate='2026-09-07', entries=entries, notes=[])
        async with factory() as db:
            async def excel(): await import_printed_timetable(db, term, courses, notes)
            async def portal(): await timetable_import_portal(payload, db)
            if portal_first:
                await portal(); await excel()
            else:
                await excel(); await portal()
            assert len((await db.scalars(select(Course))).all()) == 2
            assert len((await db.scalars(select(CourseRule))).all()) == 2
            assert len((await db.scalars(select(CourseSession))).all()) == 6
        await engine.dispose()
    asyncio.run(run())
