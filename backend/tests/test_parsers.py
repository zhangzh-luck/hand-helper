from pathlib import Path

import pytest

from app.importers.academic_files import ImportParseError, parse_grade_file, parse_printed_timetable_grid, parse_week_expression


@pytest.mark.parametrize(("expression", "expected"), [("1-16周", set(range(1, 17))), ("1,3,5,7周", {1, 3, 5, 7}), ("1-16周(单)", set(range(1, 17, 2))), ("9-16周", set(range(9, 17))), ("第1-4,7-10周", {1, 2, 3, 4, 7, 8, 9, 10})])
def test_week_expressions(expression, expected):
    assert parse_week_expression(expression) == expected


def test_invalid_week_expression():
    with pytest.raises(ImportParseError):
        parse_week_expression("明年再说")


def test_grade_html_parser_keeps_optional_empty_fields():
    html = (Path(__file__).parent / "fixtures" / "grades.html").read_bytes()
    term_id, grades = parse_grade_file(html, "grades.html", "2025-2026-2")
    assert term_id == "2025-2026-2"
    assert len(grades) == 1 and grades[0].course_code == "C001" and grades[0].usual_score is None and grades[0].grade_point == 3.8


def test_grade_file_requires_term_when_file_has_none():
    with pytest.raises(ImportParseError, match="未标明学期"):
        parse_grade_file("<table><tr><th>课程名称</th><th>成绩</th></tr><tr><td>测试</td><td>90</td></tr></table>".encode("utf-8"), "grades.html")


def test_grade_html_preserves_source_and_exam_fields_across_reordering():
    header = "<tr><th>开课学期</th><th>补重学期</th><th>课程编号</th><th>课程名称</th><th>技能成绩</th><th>成绩</th><th>考试性质</th><th>操作</th></tr>"
    def row(source, score, term, exam):
        return (f"<tr><td>2024-2025-2</td><td>{term}</td><td>C1</td><td>物理</td>"
                f"<td>91.68</td><td>{score}</td><td>{exam}</td>"
                f"<td><a href='/detail?cj0708id={source}&amp;jx0404id=task-{source}'>查看</a></td></tr>")
    rows = [row("synthetic-a", "59", "2024-2025-2", "重修一"),
            row("synthetic-b", "77", "2025-2026-2", "重修一")]
    def parse(items):
        return parse_grade_file(("<table>" + header + "".join(items) + "</table>").encode(), "grades.html", "2024-2025-2")[1]
    first, second = parse(rows), parse(list(reversed(rows)))
    assert {x.cj0708id: x.source_grade_id for x in first} == {x.cj0708id: x.source_grade_id for x in second}
    assert first[0].retake_flag and not first[0].makeup_flag
    assert first[0].retake_term == "2024-2025-2" and first[1].retake_term == "2025-2026-2"
    assert first[0].skill_score == "91.68" and first[0].jx0404id == "task-synthetic-a"


@pytest.mark.parametrize(("term", "count"), [("2024-2025-1", 14), ("2024-2025-2", 19),
                                           ("2025-2026-1", 19), ("2025-2026-2", 12)])
def test_synthetic_semester_exports_keep_all_rows(term, count):
    header = "<tr><th>开课学期</th><th>课程编号</th><th>课程名称</th><th>成绩</th><th>考试性质</th></tr>"
    rows = "".join(f"<tr><td>{term}</td><td>C{i}</td><td>脱敏课程{i}</td><td>0</td><td>正常考试</td></tr>" for i in range(count))
    parsed_term, grades = parse_grade_file(("<table>" + header + rows + "</table>").encode(), "grades.html", term)
    assert parsed_term == term and len(grades) == count
    assert len({grade.source_grade_id for grade in grades}) == count


def test_retake_records_and_decimal_values_remain_distinct():
    header = "<tr><th>开课学期</th><th>补重学期</th><th>课程编号</th><th>课程名称</th><th>技能成绩</th><th>成绩</th><th>学分</th><th>考试性质</th><th>操作</th></tr>"
    rows = [("2024-2025-1", "", "A", "59", "正常考试"),
            ("2024-2025-1", "2025-2026-1", "A", "85", "重修一"),
            ("2024-2025-1", "", "B", "55", "正常考试"),
            ("2024-2025-2", "2024-2025-2", "B", "59", "重修一"),
            ("2024-2025-2", "2025-2026-2", "B", "77", "重修一")]
    def build(index, row):
        original, retake, code, score, exam = row
        return (f"<tr><td>{original}</td><td>{retake}</td><td>{code}</td><td>脱敏课程{code}</td>"
                f"<td>91.68</td><td>{score}</td><td>2.5</td><td>{exam}</td>"
                f"<td><a href='?cj0708id=record-{index}&amp;jx0404id=task-{index}'>查看</a></td></tr>")
    content = ("<table>" + header + "".join(build(i, row) for i, row in enumerate(rows)) + "</table>").encode()
    grades = parse_grade_file(content, "grades.html", "2024-2025-1")[1]
    assert len({grade.source_grade_id for grade in grades}) == 5
    assert [g.retake_flag for g in grades] == [False, True, False, True, True]
    assert grades[-1].retake_term == "2025-2026-2" and grades[-1].skill_score == "91.68"
    assert grades[-1].credits == 2.5


def test_timetable_grid_parser_keeps_teacher_and_week_rule():
    rows = [["云南师范大学 学生个人课表"], ["学年学期：2026-2027-1"], ["时间", "星期一"], ["08:30-10:05", "就业指导\n(信息学院02)\n脱敏教师\n9-16[周]\n脱敏教室\n[01-02]节"]]
    term_id, courses = parse_printed_timetable_grid(rows)
    assert term_id == "2026-2027-1"
    assert courses[0].week_expression == "9-16周" and courses[0].start_period == 1 and courses[0].end_period == 2
