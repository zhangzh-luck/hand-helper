"""Re-import a synthetic four-semester 0018 database without changing IDs."""
import asyncio
from dataclasses import replace
import hashlib
import os
import sqlite3
import subprocess
import sys
from types import SimpleNamespace
from pathlib import Path

from argon2 import PasswordHasher
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
import pytest
from app.importers.academic_files import parse_grade_file


def test_legacy_four_semester_upgrade_and_reimport(tmp_path, monkeypatch):
    root = Path(__file__).resolve().parents[1]
    path = tmp_path / "legacy.sqlite"
    env = {**os.environ, "ADMIN_USERNAME": "test", "ADMIN_PASSWORD_HASH": PasswordHasher().hash("test-password"),
           "SESSION_SECRET": "synthetic-test-secret-at-least-32-bytes", "DATABASE_URL": f"sqlite+aiosqlite:///{path.as_posix()}"}
    for name in ("ADMIN_USERNAME", "ADMIN_PASSWORD_HASH", "SESSION_SECRET", "DATABASE_URL"):
        monkeypatch.setenv(name, env[name])
    from app.db_models import Grade
    from app.services import import_grades, plan_grade_import
    subprocess.run([sys.executable, "-m", "alembic", "upgrade", "0018_life_mvp"], cwd=root, env=env, check=True, capture_output=True)
    terms = [("2024-2025-1", 14), ("2024-2025-2", 19), ("2025-2026-1", 19), ("2025-2026-2", 12)]
    parsed = []
    conn = sqlite3.connect(path)
    for tid, (term, count) in enumerate(terms, 1):
        conn.execute("INSERT INTO academic_terms (id,source_term_id,academic_year,term_number,display_name,is_current,created_at,updated_at) VALUES (?,?,?,?,?,0,CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)", (tid, term, term[:9], term[-1], term))
        header = "<tr><th>开课学期</th><th>补重学期</th><th>课程编号</th><th>课程名称</th><th>成绩</th><th>学分</th><th>绩点</th><th>考试性质</th><th>操作</th></tr>"
        special = {1: {0: ("A", 59, "", "正常考试"), 1: ("A", 85, "2025-2026-1", "重修一"),
                       2: ("B", 55, "", "正常考试")},
                   2: {0: ("B", 59, "2024-2025-2", "重修一"), 1: ("B", 77, "2025-2026-2", "重修一")}}
        def make_row(i):
            code, score, retake, exam = special.get(tid, {}).get(i, (f"C{i}", 60 + i, "", "正常考试"))
            return f"<tr><td>{term}</td><td>{retake}</td><td>{code}</td><td>脱敏课程{code}</td><td>{score}</td><td>2.5</td><td>3</td><td>{exam}</td><td><a href='?cj0708id=T{tid}-{i}&amp;jx0404id=J{tid}-{i}'>查看</a></td></tr>"
        rows = "".join(make_row(i) for i in range(count))
        content = ("<table>" + header + rows + "</table>").encode()
        grades = parse_grade_file(content, "grades.html", term)[1]
        parsed.append((term, grades))
        for index, g in enumerate(grades, 1):
            old_key = hashlib.sha256(f"imported-grade|{term}|{g.course_code}|{g.course_name}|{g.score or ''}|{index}".encode()).hexdigest()
            assert old_key == g.legacy_source_id
            conn.execute("INSERT INTO grades (source_grade_id,term_id,course_code,course_name,credits,score,grade_point,exam_type,makeup_flag,retake_flag,source_hash,synced_at,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,0,0,'old',CURRENT_TIMESTAMP,CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)", (old_key, tid, g.course_code, g.course_name, g.credits, g.score, g.grade_point, g.exam_type))
    conn.commit()
    before = conn.execute("SELECT id,term_id,score,credits,grade_point FROM grades ORDER BY id").fetchall()
    def statistics(rows):
        credits = sum(row[3] for row in rows)
        return (len(rows), credits, sum(float(row[2]) for row in rows) / len(rows),
                sum(row[3] * row[4] for row in rows) / credits,
                sum(float(row[2]) < 60 for row in rows))
    assert statistics(before) == (64, 160.0, 68.28125, 3.0, 3)
    conn.close()
    subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=root, env=env, check=True, capture_output=True)
    with sqlite3.connect(path) as conn:
        conn.execute("INSERT INTO grades (source_grade_id,term_id,course_code,course_name,credits,score,grade_point,exam_type,makeup_flag,retake_flag,source_hash,synced_at,created_at,updated_at) SELECT 'synthetic-duplicate',term_id,course_code,course_name,credits,score,grade_point,exam_type,makeup_flag,retake_flag,source_hash,synced_at,created_at,updated_at FROM grades WHERE id=1")

    async def verify():
        engine = create_async_engine(f"sqlite+aiosqlite:///{path.as_posix()}")
        factory = async_sessionmaker(engine, expire_on_commit=False)
        async with factory() as db:
            counts, token, _ = await plan_grade_import(db, parsed[0][0], parsed[0][1])
            assert counts["ambiguous"] > 0
            with pytest.raises(ValueError, match="歧义"):
                await import_grades(db, parsed[0][0], parsed[0][1], token)
        with sqlite3.connect(path) as conn:
            conn.execute("DELETE FROM grades WHERE source_grade_id='synthetic-duplicate'")
        for term, grades in parsed:
            async with factory() as db:
                counts, token, _ = await plan_grade_import(db, term, grades)
                assert counts["backfilled"] == len(grades) and not counts["ambiguous"] and not counts["possible_duplicates"]
                with pytest.raises(ValueError, match="升级客户端"):
                    await import_grades(db, term, grades)
                with pytest.raises(ValueError, match="升级客户端"):
                    await import_grades(db, term, [*grades, replace(grades[0], course_code="new-code", course_name="new-name", cj0708id="new-id")])
                with pytest.raises(ValueError, match="重新预览"):
                    await import_grades(db, term, [replace(grades[0], score="0"), *grades[1:]], token)
                with pytest.raises(ValueError, match="重新预览"):
                    await import_grades(db, "2026-2027-1", grades, token)
                from app.config import get_settings
                settings = get_settings()
                with monkeypatch.context() as scoped:
                    scoped.setattr("app.services.get_settings", lambda: SimpleNamespace(admin_username="different-owner", session_secret=settings.session_secret))
                    with pytest.raises(ValueError, match="重新预览"):
                        await import_grades(db, term, grades, token)
                await import_grades(db, term, grades, token)
            async with factory() as db:
                counts, token, _ = await plan_grade_import(db, term, list(reversed(grades)))
                assert counts["unchanged"] == len(grades)
                await import_grades(db, term, list(reversed(grades)), token)
        async with factory() as db:
            rows = (await db.scalars(select(Grade).order_by(Grade.id))).all()
            assert [(x.id, x.term_id, x.score, x.credits, x.grade_point) for x in rows] == before
            assert statistics([(x.id, x.term_id, x.score, x.credits, x.grade_point) for x in rows]) == statistics(before)
            assert all(row.cj0708id for row in rows)
        await engine.dispose()
    asyncio.run(verify())
    assert len(before) == 64
