from __future__ import annotations

import hashlib
import html as html_module
import re
from urllib.parse import unquote
from dataclasses import dataclass

from bs4 import BeautifulSoup


class ImportParseError(ValueError):
    """用户上传的导出文件无法按已支持格式识别。"""


@dataclass
class RawCourse:
    source_course_id: str
    course_code: str
    course_name: str
    teacher: str | None
    credits: float | None
    classroom: str | None
    campus: str | None
    weekday: int
    start_period: int | None
    end_period: int | None
    start_time: str
    end_time: str
    week_expression: str
    raw_text: str = ""
    class_label: str | None = None
    legacy_source_id: str | None = None


@dataclass
class RawTimetableNote:
    source_note_id: str
    raw_text: str


@dataclass
class RawGrade:
    source_grade_id: str
    course_code: str
    course_name: str
    course_type: str | None
    credits: float | None
    score: str | None
    final_exam_score: str | None = None
    usual_score: str | None = None
    grade_point: float | None = None
    weighted_grade_point: float | None = None
    exam_type: str | None = None
    makeup_flag: bool = False
    retake_flag: bool = False
    raw_text: str = ""
    original_term: str | None = None
    retake_term: str | None = None
    course_attribute: str | None = None
    elective_category: str | None = None
    planned_course: str | None = None
    skill_score: str | None = None
    midterm_score: str | None = None
    validity: str | None = None
    grade_label: str | None = None
    cj0708id: str | None = None
    jx0404id: str | None = None
    legacy_source_id: str | None = None


_TERM_PATTERN = re.compile(r"(20\d{2})\s*[-—–－]\s*(20\d{2})\s*[-—–－]?\s*([12])")
_PRINTED_TERM_PATTERN = re.compile(r"学年学期\s*[：:]\s*(\d{4}-\d{4}-[12])")
_PRINTED_WEEK_PATTERN = re.compile(r"(?:第\s*)?([0-9,，、\-—\s]+)\s*(?:\[|（|\()?[周週](?:\]|）|\))?\s*(?:[（(]([单双])[）)]|([单双]))?")
_PRINTED_PERIOD_PATTERN = re.compile(r"\[(\d{1,2})(?:\s*[-—至]\s*(\d{1,2}))+\]\s*节")


def validate_term_id(value: str) -> str:
    if not re.fullmatch(r"20\d{2}-20\d{2}-[12]", value.strip()):
        raise ImportParseError("学期格式应为 YYYY-YYYY-1 或 YYYY-YYYY-2")
    return value.strip()


def _term_from_text(value: str) -> str | None:
    printed = _PRINTED_TERM_PATTERN.search(value)
    if printed:
        return printed.group(1)
    match = _TERM_PATTERN.search(value)
    return f"{match.group(1)}-{match.group(2)}-{match.group(3)}" if match else None


def _normalise_printed_week_expression(value: str) -> str | None:
    match = _PRINTED_WEEK_PATTERN.search(value)
    if not match:
        return None
    weeks = re.sub(r"\s+", "", match.group(1)).replace('，', ',').replace('、', ',').replace('—', '-')
    parity = match.group(2) or match.group(3)
    return f"{weeks}周" + (f"({parity})" if parity else "")


def _is_class_label(value: str) -> bool:
    return value.startswith(("(", "（")) and value.endswith((")", "）")) and bool(re.search(r"\d", value))


def parse_week_expression(expression: str) -> set[int]:
    raw = expression.strip().replace("，", ",").replace("第", "").replace("周", "")
    if not raw:
        raise ImportParseError("周次规则为空")
    odd, even = "单" in raw, "双" in raw
    if odd and even:
        raise ImportParseError(f"周次规则冲突: {expression}")
    raw = raw.replace("(单)", "").replace("（单）", "").replace("(双)", "").replace("（双）", "").replace("单", "").replace("双", "")
    weeks: set[int] = set()
    for part in filter(None, (item.strip() for item in raw.split(","))):
        match = re.fullmatch(r"(\d+)\s*-\s*(\d+)", part)
        if match:
            start, end = map(int, match.groups())
            if start < 1 or end < start or end > 60:
                raise ImportParseError(f"非法周次范围: {part}")
            weeks.update(range(start, end + 1))
        elif part.isdigit() and 1 <= int(part) <= 60:
            weeks.add(int(part))
        else:
            raise ImportParseError(f"无法解析周次规则: {expression}")
    if not weeks:
        raise ImportParseError(f"无法解析周次规则: {expression}")
    return {week for week in weeks if (not odd or week % 2) and (not even or not week % 2)}


def parse_printed_timetable_document(rows: list[list[str]]) -> tuple[str, list[RawCourse], list[RawTimetableNote]]:
    if len(rows) < 4:
        raise ImportParseError("课表文件结构变化：缺少课程网格")
    term_id = _term_from_text(" ".join(" ".join(row) for row in rows[:3]))
    if not term_id:
        raise ImportParseError("课表文件结构变化：未找到学年学期")
    courses: list[RawCourse] = []
    notes: list[RawTimetableNote] = []
    seen: dict[str, RawCourse] = {}
    for row in rows[3:]:
        if row and str(row[0]).strip().startswith("备注"):
            text = " ".join(str(value or "").strip() for value in row[1:]).strip()
            text = re.sub(r"^备注\s*[：:]\s*", "", text)
            for note in re.split(r"[;；]", text):
                note = note.strip()
                if note:
                    note_id = hashlib.sha256(f"printed-note|{term_id}|{note}".encode()).hexdigest()
                    if note_id not in {item.source_note_id for item in notes}:
                        notes.append(RawTimetableNote(note_id, note))
            break
        for weekday, value in enumerate(row[1:8], start=1):
            text = str(value or "").strip()
            if not text:
                continue
            lines = [line.strip() for line in re.split(r"[\r\n]+", text) if line.strip()]
            start = 0
            cell_seen: set[str] = set()
            for index, line in enumerate(lines):
                period_match = _PRINTED_PERIOD_PATTERN.search(line)
                if not period_match:
                    continue
                block = lines[start:index + 1]
                start = index + 1
                week_index = next((i for i, item in enumerate(block) if _normalise_printed_week_expression(item)), None)
                if week_index is None or week_index == 0:
                    raise ImportParseError("课表文件结构变化：课程格缺少周次或课程名称")
                start_period, end_period = map(int, period_match.groups())
                period_values = [int(value) for value in re.findall(r"\d+", period_match.group())]
                if len(period_values) > 2 and period_values != list(range(start_period, end_period + 1)):
                    raise ImportParseError("课表节次不连续，无法安全导入")
                if not 1 <= start_period <= end_period <= 13:
                    raise ImportParseError(f"课表文件中的节次不受支持：{start_period}-{end_period}")
                week_expression = _normalise_printed_week_expression(block[week_index])
                assert week_expression
                parse_week_expression(week_expression)
                labels = [item for item in block[1:week_index] if _is_class_label(item)]
                teachers = [item for item in block[1:week_index] if not _is_class_label(item)]
                classrooms = block[week_index + 1:-1]
                if len(labels) > 1 or len(teachers) > 1 or len(classrooms) > 1:
                    raise ImportParseError("课表课程格教师或地点结构存在歧义，请核对原文件")
                block_text = "\n".join(block)
                source_id = hashlib.sha256(f"printed-v2|{term_id}|{weekday}|{block_text}".encode()).hexdigest()
                legacy_id = hashlib.sha256(f"printed-xls|{term_id}|{weekday}|{start_period}|{text}".encode()).hexdigest() if len(block) == index + 1 else None
                if source_id in cell_seen:
                    raise ImportParseError("同一课表格中存在无法区分的重复安排")
                cell_seen.add(source_id)
                if source_id in seen:
                    if seen[source_id].legacy_source_id is None:
                        seen[source_id].legacy_source_id = legacy_id
                    continue
                course = RawCourse(source_id, "", block[0], teachers[0] if teachers else None, None, classrooms[0] if classrooms else None, None, weekday, start_period, end_period, "", "", week_expression, block_text, labels[0] if len(labels) == 1 else None, legacy_id)
                seen[source_id] = course
                courses.append(course)
            if start != len(lines):
                raise ImportParseError("课表课程格存在无法识别的剩余内容")
    if not courses:
        raise ImportParseError("课表文件中没有可导入的理论课程")
    return term_id, courses, notes


def parse_printed_timetable_grid(rows: list[list[str]]) -> tuple[str, list[RawCourse]]:
    term, courses, _ = parse_printed_timetable_document(rows)
    return term, courses


def _xls_rows(content: bytes, label: str) -> list[list[str]]:
    if len(content) < 8 or not content.startswith(bytes.fromhex("D0CF11E0")):
        raise ImportParseError(f"仅支持教务系统导出的 .xls {label}文件")
    try:
        import xlrd
        workbook = xlrd.open_workbook(file_contents=content, on_demand=True, formatting_info=(label == "课表"))
        sheet = workbook.sheet_by_index(0)
        if label == "课表":
            for row_start, row_end, col_start, col_end in sheet.merged_cells:
                # A vertically merged course is represented once by its top-left cell.
                # A merge spanning weekdays has no unambiguous scheduling meaning.
                if row_start >= 3 and col_start >= 1 and col_end - col_start > 1:
                    first = str(sheet.cell_value(row_start, 0)).strip()
                    if not first.startswith("备注"):
                        raise ImportParseError("课表课程格跨星期合并，无法安全判断排课")
        return [[str(sheet.cell_value(row, col)).strip() for col in range(sheet.ncols)] for row in range(sheet.nrows)]
    except ImportParseError:
        raise
    except Exception as exc:
        raise ImportParseError(f"{label}文件无法读取，请重新从教务系统导出 .xls 文件") from exc


def parse_printed_timetable_xls(content: bytes) -> tuple[str, list[RawCourse]]:
    return parse_printed_timetable_grid(_xls_rows(content, "课表"))


def parse_printed_timetable_xls_document(content: bytes) -> tuple[str, list[RawCourse], list[RawTimetableNote]]:
    return parse_printed_timetable_document(_xls_rows(content, "课表"))


def _normalise_header(value: str) -> str:
    return re.sub(r"\s+", "", value).replace("（", "(").replace("）", ")")


_COLUMN_ALIASES = {
    "original_term": {"开课学期"},
    "retake_term": {"补重学期"},
    "course_attribute": {"课程属性"},
    "elective_category": {"通选课成类别", "通选课类别", "通选课程类别"},
    "planned_course": {"是否计划内课程"},
    "skill_score": {"技能成绩"},
    "midterm_score": {"期中成绩"},
    "validity": {"是否有效"},
    "grade_label": {"成绩标识"},
    "course_code": {"课程编号", "课程代码", "课程号"},
    "course_name": {"课程名称", "课程名"},
    "course_type": {"课程性质", "课程类别", "课程类型"},
    "usual_score": {"平时成绩", "平时"},
    "final_exam_score": {"期末成绩", "期末", "卷面成绩"},
    "score": {"成绩", "总评成绩", "最终成绩", "总成绩"},
    "credits": {"学分", "学分数"},
    "grade_point": {"绩点"},
    "weighted_grade_point": {"学分绩点", "加权绩点"},
    "makeup_retake": {"补重学期", "补考重修", "补考/重修"},
    "exam_type": {"考试性质", "考试类型"},
}


def _number(value: str | None) -> float | None:
    if not value:
        return None
    match = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)\s*", value)
    return float(match.group(1)) if match else None


def _field(row: dict[str, str], name: str) -> str:
    aliases = _COLUMN_ALIASES[name]
    return next((value for header, value in row.items() if _normalise_header(header) in aliases), "").strip()


def _grades_from_rows(rows: list[list[str]], term_id: str) -> list[RawGrade]:
    headers: list[str] | None = None
    data_rows: list[list[str]] = []
    for index, row in enumerate(rows):
        normalised = {_normalise_header(value) for value in row if value}
        if normalised & _COLUMN_ALIASES["course_name"] and normalised & _COLUMN_ALIASES["score"]:
            headers = row
            data_rows = rows[index + 1:]
            break
    if not headers:
        raise ImportParseError("成绩文件缺少“课程名称”和“成绩”表头")
    grades: list[RawGrade] = []
    for index, values in enumerate(data_rows, start=1):
        if not any(values):
            continue
        row = dict(zip(headers, values, strict=False))
        course_name = _field(row, "course_name")
        if not course_name:
            continue
        course_code = _field(row, "course_code")
        score = _field(row, "score") or None
        cj_id = row.get("__cj0708id", "").strip() or None
        task_id = row.get("__jx0404id", "").strip() or None
        # Without a verified source ID, retain changed records rather than guessing an update.
        identity = f"cj0708id|{term_id}|{cj_id}" if cj_id else "fallback|" + term_id + "|" + "|".join(values)
        source_id = hashlib.sha256(identity.encode()).hexdigest()
        exam_type = _field(row, "exam_type") or None
        grades.append(RawGrade(
            source_grade_id=source_id, course_code=course_code, course_name=course_name,
            course_type=_field(row, "course_type") or None, credits=_number(_field(row, "credits")),
            score=score, final_exam_score=_field(row, "final_exam_score") or None,
            usual_score=_field(row, "usual_score") or None, grade_point=_number(_field(row, "grade_point")),
            weighted_grade_point=_number(_field(row, "weighted_grade_point")), exam_type=exam_type,
            makeup_flag=bool(exam_type and "补考" in exam_type), retake_flag=bool(exam_type and "重修" in exam_type),
            raw_text=" | ".join(f"{key}={value}" for key, value in row.items()),
            **{key: _field(row, key) or None for key in ("original_term", "retake_term", "course_attribute", "elective_category", "planned_course", "skill_score", "midterm_score", "validity", "grade_label")},
            cj0708id=cj_id, jx0404id=task_id,
            legacy_source_id=hashlib.sha256(f"imported-grade|{term_id}|{course_code}|{course_name}|{score or ''}|{index}".encode()).hexdigest(),
        ))
    if not grades:
        raise ImportParseError("成绩文件中没有可导入的课程成绩")
    return grades


def parse_grades_html(html: str, term_id: str) -> list[RawGrade]:
    soup = BeautifulSoup(html, "lxml")
    for table in soup.find_all("table"):
        rows = []
        for row in table.find_all("tr"):
            cells = row.find_all(["th", "td"], recursive=False)
            values = [cell.get_text(" ", strip=True) for cell in cells]
            if any("课程名称" in value for value in values) and any("成绩" in value for value in values):
                values += ["__cj0708id", "__jx0404id"]
            else:
                markup = html_module.unescape(str(row))
                def source_id(name: str) -> str:
                    matches = set(re.findall(r"[?&]" + name + r"=([^&\"'\s;)]+)", markup))
                    if len(matches) > 1:
                        raise ImportParseError(f"成绩记录包含冲突的 {name}")
                    return unquote(next(iter(matches))) if matches else ""
                values += [source_id("cj0708id"), source_id("jx0404id")]
            rows.append(values)
        try:
            return _grades_from_rows(rows, term_id)
        except ImportParseError:
            continue
    raise ImportParseError("成绩文件中未找到包含“课程名称”和“成绩”的表格")


def parse_grade_file(content: bytes, filename: str, selected_term_id: str | None = None) -> tuple[str, list[RawGrade]]:
    name = filename.lower()
    explicit_term = validate_term_id(selected_term_id) if selected_term_id else None
    if name.endswith((".html", ".htm")) or content.lstrip().startswith(b"<"):
        for encoding in ("utf-8", "gb18030"):
            try:
                html = content.decode(encoding)
                term_id = explicit_term or _term_from_text(BeautifulSoup(html, "lxml").get_text(" ", strip=True))
                if not term_id:
                    raise ImportParseError("成绩文件未标明学期，请先在页面选择学期")
                return term_id, parse_grades_html(html, term_id)
            except UnicodeDecodeError:
                continue
        raise ImportParseError("成绩 HTML 文件编码无法识别")
    if not name.endswith(".xls"):
        raise ImportParseError("目前支持教务系统导出的 .xls 成绩文件或保存的 .html 成绩表")
    rows = _xls_rows(content, "成绩")
    term_id = explicit_term or _term_from_text(" ".join(" ".join(row) for row in rows[:8]))
    if not term_id:
        raise ImportParseError("成绩文件未标明学期，请先在页面选择学期")
    return term_id, _grades_from_rows(rows, term_id)
