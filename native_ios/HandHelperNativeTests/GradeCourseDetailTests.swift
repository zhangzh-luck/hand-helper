import Foundation
import XCTest
@testable import HandHelperNative

final class GradeCourseDetailTests: XCTestCase {
    func testDisplayScoreOnlyUsesProgressForValidPercentages() {
        XCTAssertEqual(GradeDetailDisplay.percentScore("0"), 0)
        XCTAssertEqual(GradeDetailDisplay.percentScore("91.68"), 91.68)
        XCTAssertEqual(GradeDetailDisplay.percentScore("100"), 100)
        XCTAssertNil(GradeDetailDisplay.percentScore("优秀"))
        XCTAssertNil(GradeDetailDisplay.percentScore("101"))
        XCTAssertNil(GradeDetailDisplay.percentScore(""))
    }

    func testTermFormattingAndResponsiveThreshold() {
        XCTAssertEqual(GradeDetailDisplay.term("2025-2026-2"), "2025–2026 学年 · 第 2 学期")
        XCTAssertEqual(GradeDetailDisplay.term("未知"), "未知")
        XCTAssertFalse(GradeDetailDisplay.useTwoColumns(width: 759, accessibilitySize: false))
        XCTAssertTrue(GradeDetailDisplay.useTwoColumns(width: 760, accessibilitySize: false))
        XCTAssertFalse(GradeDetailDisplay.useTwoColumns(width: 1000, accessibilitySize: true))
    }

    func testTeacherDisplayDeduplicatesWithoutLosingMultipleTeachers() throws {
        let json = #"[{"rule_id":1,"teacher_raw":"教师甲(讲师),教师乙(教授)","teacher_details":[{"name":"教师甲","title":"讲师","raw":"教师甲(讲师)"},{"name":"教师乙","title":"教授","raw":"教师乙(教授)"}],"classroom":null,"weekday":1,"start_period":1,"end_period":2,"week_expression":null,"class_label":null},{"rule_id":2,"teacher_raw":"教师甲(讲师)","teacher_details":[{"name":"教师甲","title":"讲师","raw":"教师甲(讲师)"}],"classroom":null,"weekday":2,"start_period":3,"end_period":4,"week_expression":null,"class_label":null}]"#
        let rules = try JSONDecoder().decode([GradeAssociationRule].self, from: Data(json.utf8))
        XCTAssertEqual(GradeDetailDisplay.teachers(rules), ["教师甲(讲师)", "教师乙(教授)"])
        XCTAssertEqual(GradeDetailDisplay.teacherPresentations(rules), [
            .init(name: "教师甲", title: "讲师"), .init(name: "教师乙", title: "教授")
        ])
    }

    func testTeacherPresentationPreservesUnstructuredText() throws {
        let json = #"[{"rule_id":1,"teacher_raw":"教师甲、教师乙（职称未确认）","teacher_details":null,"classroom":null,"weekday":1,"start_period":1,"end_period":2,"week_expression":null,"class_label":null},{"rule_id":2,"teacher_raw":"教师甲、教师乙（职称未确认）","teacher_details":null,"classroom":null,"weekday":2,"start_period":1,"end_period":2,"week_expression":null,"class_label":null}]"#
        let rules = try JSONDecoder().decode([GradeAssociationRule].self, from: Data(json.utf8))
        XCTAssertEqual(GradeDetailDisplay.teacherPresentations(rules), [
            .init(name: "教师甲、教师乙（职称未确认）", title: nil)
        ])
    }

    func testAssociationStatesAndUnknownStatusDecode() throws {
        for status in ["verified", "candidate", "ambiguous", "unmatched", "unavailable", "future_state"] {
            let json = """
            {"grade_id":1,"grade_term_id":2,"status":"\(status)","basis":[],"teaching_term":null,"reason":"test","candidates":[]}
            """
            let value = try JSONDecoder().decode(GradeAssociation.self, from: Data(json.utf8))
            XCTAssertEqual(value.status, status)
            XCTAssertTrue(value.candidates.isEmpty)
        }
    }

    func testMultipleTeachersLocationsRulesAndNoteDecode() throws {
        let json = #"{"grade_id":1,"grade_term_id":2,"status":"candidate","basis":["名称"],"teaching_term":"2024-2025-1","reason":"候选","candidates":[{"class_label":"班01","rules":[{"rule_id":1,"teacher_raw":"教师甲(讲师)","teacher_details":[{"name":"教师甲","title":"讲师","raw":"教师甲(讲师)"}],"classroom":"教室A","weekday":1,"start_period":1,"end_period":2,"week_expression":"1-16周","class_label":"班01"},{"rule_id":2,"teacher_raw":"教师乙","teacher_details":null,"classroom":"教室B","weekday":2,"start_period":3,"end_period":4,"week_expression":"1-8周","class_label":"班01"}],"notes":[{"id":5,"raw_text":"课程设计"}]}]}"#
        let value = try JSONDecoder().decode(GradeAssociation.self, from: Data(json.utf8))
        let candidate = try XCTUnwrap(value.candidates.first)
        XCTAssertEqual(candidate.rules.count, 2)
        XCTAssertEqual(candidate.rules.first?.teacherDetails?.first?.title, "讲师")
        XCTAssertEqual(candidate.rules.last?.classroom, "教室B")
        XCTAssertEqual(candidate.notes.first?.rawText, "课程设计")
    }

    func testNoteOnlyCandidateDoesNotCreateRules() throws {
        let json = #"{"grade_id":1,"grade_term_id":2,"status":"candidate","basis":["名称"],"teaching_term":null,"reason":"备注","candidates":[{"class_label":null,"rules":[],"notes":[{"id":5,"raw_text":"实践"}]}]}"#
        let value = try JSONDecoder().decode(GradeAssociation.self, from: Data(json.utf8))
        XCTAssertTrue(try XCTUnwrap(value.candidates.first).rules.isEmpty)
    }

    func testLookupNeverUsesAnotherGradeOrTerm() throws {
        let json = #"[{"grade_id":1,"grade_term_id":2,"status":"candidate","basis":[],"teaching_term":null,"reason":"test","candidates":[]}]"#
        let results = try JSONDecoder().decode([GradeAssociation].self, from: Data(json.utf8))
        XCTAssertNotNil(GradeAssociationLookup.find(results, gradeID: 1, termID: 2))
        XCTAssertNil(GradeAssociationLookup.find(results, gradeID: 2, termID: 2))
        XCTAssertNil(GradeAssociationLookup.find(results, gradeID: 1, termID: 3))
    }

    func testScoresPreserveZeroDecimalTextAndMissing() throws {
        let json = #"[{"id":1,"term_id":8,"course_code":"A","course_name":"课程","course_type":null,"credits":0,"score":"0","final_exam_score":null,"usual_score":null,"grade_point":0,"weighted_grade_point":null,"exam_type":null,"makeup_flag":false,"retake_flag":false,"skill_score":"91.68"},{"id":2,"term_id":8,"course_code":"B","course_name":"课程二","course_type":null,"credits":null,"score":"优秀","final_exam_score":null,"usual_score":null,"grade_point":null,"weighted_grade_point":null,"exam_type":null,"makeup_flag":false,"retake_flag":false}]"#
        let values = try JSONDecoder().decode([GradeRecord].self, from: Data(json.utf8))
        XCTAssertEqual(values[0].score, "0")
        XCTAssertEqual(values[0].skillScore, "91.68")
        XCTAssertEqual(values[0].credits, 0)
        XCTAssertEqual(values[1].score, "优秀")
        XCTAssertNil(values[1].credits)
    }

    func testHistoryUsesCodeAndPreservesDistinctExamIdentities() throws {
        let json = #"[{"id":1,"term_id":1,"course_code":"PHY","course_name":"物理","course_type":null,"credits":3,"score":"55","final_exam_score":null,"usual_score":null,"grade_point":0,"weighted_grade_point":null,"exam_type":"正常考试","makeup_flag":false,"retake_flag":false},{"id":2,"term_id":2,"course_code":"PHY","course_name":"物理","course_type":null,"credits":3,"score":"59","final_exam_score":null,"usual_score":null,"grade_point":0,"weighted_grade_point":null,"exam_type":"重修一","makeup_flag":false,"retake_flag":true},{"id":3,"term_id":2,"course_code":"PHY","course_name":"物理","course_type":null,"credits":3,"score":"77","final_exam_score":null,"usual_score":null,"grade_point":2.7,"weighted_grade_point":null,"exam_type":"重修一","makeup_flag":false,"retake_flag":true},{"id":4,"term_id":2,"course_code":"OTHER","course_name":"物理","course_type":null,"credits":null,"score":null,"final_exam_score":null,"usual_score":null,"grade_point":null,"weighted_grade_point":null,"exam_type":null,"makeup_flag":false,"retake_flag":false}]"#
        var records = try JSONDecoder().decode([GradeRecord].self, from: Data(json.utf8))
        let history = GradeHistory.records(for: records[0], all: records)
        XCTAssertEqual(history.map(\.id), [1, 2, 3])
        XCTAssertEqual(history.map(\.score), ["55", "59", "77"])
        XCTAssertNil(GradeHistory.numericChange(history))
        records[0].originalTerm = "2024-2025-1"
        records[1].retakeTerm = "2024-2025-2"
        records[2].retakeTerm = "2025-2026-2"
        XCTAssertEqual(GradeHistory.numericChange(Array(records.prefix(3))), "22")
        records[2].retakeTerm = "2024-2025-2"
        XCTAssertNil(GradeHistory.numericChange(Array(records.prefix(3))))
    }
}
