import Foundation

/// The complete response item is retained even though this batch presents it read-only.
struct GradeImportItem: Decodable, Equatable {
    let courseCode: String
    let courseName: String
    let courseType: String?
    let credits: Double?
    let score: String?
    let finalExamScore: String?
    let usualScore: String?
    let gradePoint: Double?
    let weightedGradePoint: Double?
    let examType: String?
    let makeupFlag: Bool
    let retakeFlag: Bool
    let sourceGradeID: String
    var originalTerm: String? = nil
    var retakeTerm: String? = nil
    var courseAttribute: String? = nil
    var electiveCategory: String? = nil
    var plannedCourse: String? = nil
    var skillScore: String? = nil
    var midtermScore: String? = nil
    var validity: String? = nil
    var gradeLabel: String? = nil
    var cj0708id: String? = nil
    var jx0404id: String? = nil

    enum CodingKeys: String, CodingKey {
        case courseCode = "course_code"
        case courseName = "course_name"
        case courseType = "course_type"
        case credits, score
        case finalExamScore = "final_exam_score"
        case usualScore = "usual_score"
        case gradePoint = "grade_point"
        case weightedGradePoint = "weighted_grade_point"
        case examType = "exam_type"
        case makeupFlag = "makeup_flag"
        case retakeFlag = "retake_flag"
        case sourceGradeID = "source_grade_id"
        case originalTerm = "original_term", retakeTerm = "retake_term"
        case courseAttribute = "course_attribute", electiveCategory = "elective_category"
        case plannedCourse = "planned_course", skillScore = "skill_score", midtermScore = "midterm_score"
        case validity, gradeLabel = "grade_label", cj0708id, jx0404id
    }
}

struct GradeImportPreview: Decodable, Equatable {
    let sourceTermID: String
    let grades: [GradeImportItem]
    var reconciliation: GradeImportReconciliation? = nil

    enum CodingKeys: String, CodingKey {
        case sourceTermID = "source_term_id"
        case grades
        case reconciliation
    }
}

struct GradeImportReconciliation: Decodable, Equatable {
    let added: Int
    let updated: Int
    let backfilled: Int
    let unchanged: Int
    let ambiguous: Int
    let possibleDuplicates: Int
    let unaffected: Int

    enum CodingKeys: String, CodingKey {
        case added, updated, backfilled, unchanged, ambiguous, unaffected
        case possibleDuplicates = "possible_duplicates"
    }
}

struct PendingGradeImport: Identifiable, Equatable {
    enum Phase: Equatable {
        case uploading
        case ready(GradeImportPreview)
        case failed(String)
    }

    let id: UUID
    let owner: String
    var phase: Phase
}
