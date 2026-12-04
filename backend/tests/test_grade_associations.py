from types import SimpleNamespace as Obj

import pytest


@pytest.fixture
def engine(monkeypatch, tmp_path):
    from argon2 import PasswordHasher
    monkeypatch.setenv("ADMIN_USERNAME", "test")
    monkeypatch.setenv("ADMIN_PASSWORD_HASH", PasswordHasher().hash("test-password"))
    monkeypatch.setenv("SESSION_SECRET", "test-only-secret-at-least-32-bytes")
    monkeypatch.setenv("DATABASE_URL", f"sqlite+aiosqlite:///{(tmp_path / 'unused.sqlite').as_posix()}")
    from app.grade_associations import associate_grade
    return associate_grade


def grade(**values):
    return Obj(**({"id": 1, "term_id": 1, "original_term": "2024-2025-1", "retake_term": None,
                   "exam_type": "正常考试", "course_code": "C1", "course_name": "程序设计基础",
                   "jx0404id": "task"} | values))


def course(**values):
    return Obj(**({"id": 1, "course_name": "程序设计基础", "course_code": "", "class_label": None,
                   "teacher": "教师甲(讲师)", "teacher_details": None, "classroom": "A",
                   "campus": None, "teaching_task_id": None} | values))


def rule(**values):
    return Obj(**({"id": 1, "weekday": 1, "start_period": 1, "end_period": 2,
                   "week_expression": "1-16周", "raw_text": "原文"} | values))


def test_candidate_verified_and_multiple_rules(engine):
    term = {1: "2024-2025-1"}
    rules = {"2024-2025-1": [(course(), rule()), (course(id=2, classroom="B"), rule(id=2))]}
    result = engine(grade(), term, rules, {})
    assert result["status"] == "candidate" and len(result["candidates"][0]["rules"]) == 2
    assert {r["classroom"] for r in result["candidates"][0]["rules"]} == {"A", "B"}
    verified_rules = {"2024-2025-1": [(course(teaching_task_id="task"), rule())]}
    assert engine(grade(), term, verified_rules, {})["status"] == "candidate"
    assert engine(grade(), term, verified_rules, {}, trusted_shared_task_ids=True)["status"] == "verified"


def test_terms_exams_and_unavailable(engine):
    term = {1: "2024-2025-1"}
    rules = {"2024-2025-1": [(course(), rule())], "2025-2026-1": [(course(teacher="教师乙"), rule())]}
    original = engine(grade(), term, rules, {})
    retake = engine(grade(id=2, retake_term="2025-2026-1", exam_type="重修一"), term, rules, {})
    makeup = engine(grade(id=3, retake_term="2025-2026-1", exam_type="补考"), term, rules, {})
    assert original["teaching_term"] == makeup["teaching_term"] == "2024-2025-1"
    assert retake["teaching_term"] == "2025-2026-1"
    assert retake["candidates"][0]["rules"][0]["teacher_raw"] == "教师乙"
    assert engine(grade(exam_type="重修一"), term, rules, {})["status"] == "unavailable"
    assert engine(grade(), term, {}, {})["status"] == "unavailable"
    assert engine(grade(course_name="其他", course_code="other"), term, rules, {})["status"] == "unmatched"


def test_ambiguous_classes_and_teacher_sources_never_choose(engine):
    term = {1: "2024-2025-1"}
    rules = {"2024-2025-1": [(course(class_label="01"), rule()), (course(id=2, class_label="02"), rule(id=2))]}
    result = engine(grade(), term, rules, {})
    assert result["status"] == "ambiguous" and not result["candidates"]
    rules = {"2024-2025-1": [(course(), rule()), (course(id=2, teacher="教师乙"), rule(id=2))]}
    assert engine(grade(), term, rules, {})["status"] == "ambiguous"


def test_notes_do_not_merge_theory_and_design(engine):
    term = {1: "2024-2025-1"}
    notes = {"2024-2025-1": [Obj(id=1, raw_text="程序设计基础课程设计(14-15)")]}
    assert engine(grade(), term, {}, notes)["status"] == "unmatched"
    result = engine(grade(course_name="程序设计基础课程设计"), term, {}, notes)
    assert result["status"] == "candidate" and result["candidates"][0]["rules"] == []
    assert result["candidates"][0]["notes"][0]["source"] == "imported_note"


def test_same_course_and_exam_remain_distinct_by_grade_and_retake_term(engine):
    terms = {1: "2024-2025-2"}
    rules = {"2024-2025-2": [(course(course_name="大学物理", teacher="教师甲"), rule())],
             "2025-2026-2": [(course(id=2, course_name="大学物理", teacher="教师乙"), rule(id=2))]}
    first = engine(grade(id=11, original_term="2024-2025-2", course_name="大学物理",
                         retake_term="2024-2025-2", exam_type="重修一"), terms, rules, {})
    second = engine(grade(id=12, original_term="2024-2025-2", course_name="大学物理",
                          retake_term="2025-2026-2", exam_type="重修一"), terms, rules, {})
    assert first["grade_id"] != second["grade_id"]
    assert first["candidates"][0]["rules"][0]["teacher_raw"] == "教师甲"
    assert second["candidates"][0]["rules"][0]["teacher_raw"] == "教师乙"
