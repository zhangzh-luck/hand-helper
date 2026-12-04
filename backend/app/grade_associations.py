"""Conservative, read-only associations between grades and imported timetable rules."""
from collections import defaultdict
import json
import re
import unicodedata

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from app.db_models import AcademicTerm, Course, CourseRule, Grade, TimetableNote


def normalize_name(value: str | None) -> str:
    return "".join(unicodedata.normalize("NFKC", value or "").split()).casefold()


def candidate_term(grade, terms_by_id: dict[int, str]) -> tuple[str | None, str]:
    original = grade.original_term or terms_by_id.get(grade.term_id)
    exam = grade.exam_type or ""
    if "补考" in exam:
        return original, "补考不代表重新上课，使用原开课学期查找候选"
    if "重修" in exam:
        if grade.retake_term and re.fullmatch(r"20\d{2}-20\d{2}-[12]", grade.retake_term):
            return grade.retake_term, "按重修学期查找候选，未推断重修次数"
        return None, "重修学期缺失或无效"
    if grade.retake_term and grade.retake_term != original:
        return None, "考试性质不足以判断补重学期的教学含义"
    return original, "按原开课学期查找候选"


def note_matches(name: str, text: str) -> bool:
    # Preserve boundaries: do not conflate a theory course with its course design.
    source = unicodedata.normalize("NFKC", text).strip().casefold()
    title = unicodedata.normalize("NFKC", name).strip().casefold()
    pattern = r"\s*".join(re.escape(part) for part in title.split())
    return bool(title and re.match(r"^" + pattern + r"(?=$|\s|\(\d)", source))


def associate_grade(grade, term_map, rules_by_term, notes_by_term, *, trusted_shared_task_ids=False):
    term, term_reason = candidate_term(grade, term_map)
    result = {"grade_id": grade.id, "grade_term_id": grade.term_id,
              "status": "unavailable", "basis": [], "teaching_term": term,
              "reason": term_reason, "candidates": []}
    if not term:
        return result
    rules = rules_by_term.get(term, [])
    notes = notes_by_term.get(term, [])
    if not rules and not notes:
        result["reason"] = term_reason + "；该学期无可用的已导入课表或备注"
        return result
    matching = []
    strength = "名称"
    if trusted_shared_task_ids and grade.jx0404id:
        matching = [(c, r) for c, r in rules if c.teaching_task_id and c.teaching_task_id == grade.jx0404id]
        if matching:
            strength = "已验证教学任务标识"
    if not matching and grade.course_code:
        matching = [(c, r) for c, r in rules if c.course_code and c.course_code == grade.course_code]
        if matching:
            strength = "课程编号"
    if not matching:
        matching = [(c, r) for c, r in rules if normalize_name(c.course_name) == normalize_name(grade.course_name)]
    matched_notes = [{"id": n.id, "raw_text": n.raw_text, "source": "imported_note"}
                     for n in notes if note_matches(grade.course_name, n.raw_text)]
    if not matching and not matched_notes:
        result.update(status="unmatched", basis=["同学期完整名称／可用编号"], reason=term_reason + "；未找到候选")
        return result
    labels = {c.class_label for c, _ in matching}
    task_ids = {c.teaching_task_id for c, _ in matching if c.teaching_task_id}
    teachers = {c.teacher for c, _ in matching if c.teacher}
    ambiguous = len(labels) > 1 or len(task_ids) > 1 or (matching and labels == {None} and len(teachers) > 1 and strength != "已验证教学任务标识")
    # Class-less differing teacher records cannot safely be assigned to one task.
    if ambiguous:
        result.update(status="ambiguous", basis=[strength], reason=term_reason + "；教学班、任务或教师来源无法安全归并")
        return result
    rule_items = []
    for c, r in matching:
        try:
            teacher_details = json.loads(c.teacher_details) if c.teacher_details else None
        except (ValueError, TypeError):
            teacher_details = None
        rule_items.append({"course_id": c.id, "rule_id": r.id, "course_name": c.course_name,
                           "class_label": c.class_label, "teacher_raw": c.teacher,
                           "teacher_details": teacher_details, "classroom": c.classroom,
                           "campus": c.campus, "weekday": r.weekday, "start_period": r.start_period,
                           "end_period": r.end_period, "week_expression": r.week_expression,
                           "raw_text": r.raw_text, "source": "imported_timetable"})
    result.update(status="verified" if strength == "已验证教学任务标识" else "candidate",
                  basis=[strength, "教学学期"], reason=term_reason + ("；仅为候选，非已确认修读关系" if strength != "已验证教学任务标识" else ""),
                  candidates=[{"rules": rule_items, "notes": matched_notes,
                               "class_label": next(iter(labels)) if len(labels) == 1 else None}])
    return result


async def grade_associations(db: AsyncSession, term_id: int | None):
    # SQLite's default SELECT behavior does not start a snapshot on its own.
    # Keep the four batched reads on the same database revision.
    if db.bind and db.bind.dialect.name == "sqlite":
        await db.execute(text("BEGIN"))
    terms = list((await db.scalars(select(AcademicTerm))).all())
    term_map = {t.id: t.source_term_id for t in terms}
    query = select(Grade).order_by(Grade.id)
    if term_id is not None:
        query = query.where(Grade.term_id == term_id)
    grades = list((await db.scalars(query)).all())
    candidate_terms = {candidate_term(g, term_map)[0] for g in grades}
    term_ids = {t.id for t in terms if t.source_term_id in candidate_terms}
    rule_rows = (await db.execute(select(Course, CourseRule).join(CourseRule, CourseRule.course_id == Course.id)
                                  .where(Course.term_id.in_(term_ids)))).all() if term_ids else []
    note_rows = list((await db.scalars(select(TimetableNote).where(TimetableNote.term_id.in_(term_ids)))).all()) if term_ids else []
    rules_by_term, notes_by_term = defaultdict(list), defaultdict(list)
    for course, rule in rule_rows:
        rules_by_term[term_map[course.term_id]].append((course, rule))
    for note in note_rows:
        notes_by_term[term_map[note.term_id]].append(note)
    return [associate_grade(g, term_map, rules_by_term, notes_by_term) for g in grades]
