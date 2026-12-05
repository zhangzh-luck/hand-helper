import SwiftUI

struct GradeAssociation: Decodable, Equatable {
    let gradeID: Int
    let gradeTermID: Int
    let status: String
    let basis: [String]
    let teachingTerm: String?
    let reason: String
    let candidates: [GradeAssociationCandidate]
    enum CodingKeys: String, CodingKey {
        case status, basis, reason, candidates
        case gradeID = "grade_id", gradeTermID = "grade_term_id", teachingTerm = "teaching_term"
    }
}

enum GradeAssociationLookup {
    static func find(_ items: [GradeAssociation], gradeID: Int, termID: Int) -> GradeAssociation? {
        items.first { $0.gradeID == gradeID && $0.gradeTermID == termID }
    }
}

struct GradeAssociationCandidate: Decodable, Equatable {
    let rules: [GradeAssociationRule]
    let notes: [GradeAssociationNote]
    let classLabel: String?
    enum CodingKeys: String, CodingKey { case rules, notes; case classLabel = "class_label" }
}

struct GradeAssociationRule: Decodable, Equatable, Identifiable {
    let ruleID: Int
    let teacherRaw: String?
    let teacherDetails: [CourseTeacher]?
    let classroom: String?
    let weekday: Int?
    let startPeriod: Int?
    let endPeriod: Int?
    let weekExpression: String?
    let classLabel: String?
    var id: Int { ruleID }
    enum CodingKeys: String, CodingKey {
        case classroom, weekday
        case ruleID = "rule_id", teacherRaw = "teacher_raw", teacherDetails = "teacher_details"
        case startPeriod = "start_period", endPeriod = "end_period", weekExpression = "week_expression"
        case classLabel = "class_label"
    }
}

struct GradeAssociationNote: Decodable, Equatable, Identifiable {
    let id: Int
    let rawText: String
    enum CodingKeys: String, CodingKey { case id; case rawText = "raw_text" }
}

@MainActor
final class GradeAssociationStore: ObservableObject {
    enum Phase: Equatable { case idle, loading, loaded([GradeAssociation]), unsupported, failed(String) }
    @Published private(set) var phases: [Int: Phase] = [:]
    private let state: AppState
    private var generation = 0
    private var tasks: [Int: Task<Void, Never>] = [:]

    init(state: AppState) { self.state = state }

    func invalidate() {
        generation += 1
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        phases.removeAll()
    }

    func load(termID: Int, force: Bool = false) {
        guard tasks[termID] == nil, state.canAccessPrivateData,
              let owner = try? state.requireCurrentAccount(revision: state.authenticationRevision) else { return }
        if !force, phases[termID] != nil { return }
        let revision = state.authenticationRevision, token = generation
        let cookie = state.sessionStore.cookie
        phases[termID] = .loading
        tasks[termID] = Task {
            defer { if generation == token { tasks[termID] = nil } }
            do {
                let result: [GradeAssociation] = try await state.api.request("GET", path: "/api/v1/grades/course-associations?term_id=\(termID)", body: nil, preserveSessionOnPasswordError: false)
                guard !Task.isCancelled, generation == token,
                      (try? state.requireCurrentAccount(revision: revision)) == owner else { return }
                phases[termID] = .loaded(result)
            } catch {
                guard !Task.isCancelled, generation == token,
                      (try? state.requireCurrentAccount(revision: revision)) == owner else { return }
                let apiError = error as? APIError
                if case .unauthorized? = apiError, state.sessionStore.cookie == cookie {
                    invalidate()
                    state.handleUnauthorized()
                } else if case .server(let status, _)? = apiError, status == 404 {
                    phases[termID] = .unsupported
                } else if case .invalidData(let status)? = apiError, status == 404 {
                    phases[termID] = .unsupported
                } else {
                    phases[termID] = .failed(error.localizedDescription)
                }
            }
        }
    }
}

struct GradeExpandedContent: View {
    let grade: GradeRecord
    let snapshot: AnalysisSnapshot?
    let phase: GradeAssociationStore.Phase
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var availableWidth: CGFloat = 0
    @State private var archiveExpanded = false
    @State private var scoreInfoVisible = false

    private var history: [GradeRecord] { GradeHistory.records(for: grade, snapshot: snapshot) }
    private var term: String? {
        snapshot?.terms.first(where: { $0.id == grade.termID })?.sourceTermID ?? grade.originalTerm
    }
    private var twoColumns: Bool { GradeDetailDisplay.useTwoColumns(width: availableWidth, accessibilitySize: dynamicTypeSize.isAccessibilitySize) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            overview
            if twoColumns {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 12) { scores; historySection }
                        .frame(maxWidth: .infinity, alignment: .top)
                    VStack(spacing: 12) { teachingSection; archive }
                        .frame(maxWidth: .infinity, alignment: .top)
                }
            } else {
                scores
                teachingSection
                historySection
                archive
            }
        }
        .padding(20)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if availableWidth != width { availableWidth = width }
        }
    }

    private var overview: some View {
        section {
            Text(grade.courseName).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            if let term { Text(GradeDetailDisplay.term(term)).font(.subheadline).foregroundStyle(.secondary) }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    accessibleMetric("总评", displayScore(grade.score))
                    accessibleMetric("学分", grade.credits.map { String($0) } ?? "未提供")
                    accessibleMetric("绩点", grade.gradePoint.map { String($0) } ?? "未提供")
                }
            } else {
                VStack(spacing: 4) {
                    HStack(spacing: 0) {
                        metricLabel("总评")
                        metricLabel("学分")
                        metricLabel("绩点")
                    }.accessibilityHidden(true)
                    HStack(alignment: .lastTextBaseline, spacing: 0) {
                        Text(displayScore(grade.score)).font(.largeTitle.bold()).frame(maxWidth: .infinity)
                            .accessibilityLabel("总评 \(displayScore(grade.score))")
                        Text(grade.credits.map { String($0) } ?? "未提供").font(.headline).frame(maxWidth: .infinity)
                            .accessibilityLabel("学分 \(grade.credits.map { String($0) } ?? "未提供")")
                        Text(grade.gradePoint.map { String($0) } ?? "未提供").font(.headline).frame(maxWidth: .infinity)
                            .accessibilityLabel("绩点 \(grade.gradePoint.map { String($0) } ?? "未提供")")
                    }
                }
                .multilineTextAlignment(.center)
            }
            let details = [grade.examType, grade.courseType].compactMap { value -> String? in
                guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return value
            }
            if !details.isEmpty { Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary) }
        }
    }

    private func metricLabel(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }
    private func accessibleMetric(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
        }.accessibilityElement(children: .combine)
    }
    private var scoreItems: [(String, String)] {
        [("技能成绩", grade.skillScore), ("平时成绩", grade.usualScore),
         ("期中成绩", grade.midtermScore), ("期末成绩", grade.finalExamScore)].compactMap { key, value in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (key, value)
        }
    }
    @ViewBuilder private var scores: some View {
        if !scoreItems.isEmpty {
            section {
                HStack {
                    Text("成绩构成").font(.headline)
                    Spacer()
                    Button { scoreInfoVisible = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("成绩构成说明")
                        .popover(isPresented: $scoreInfoVisible) {
                            Text("进度表示百分制成绩，不代表成绩权重。")
                                .font(.footnote).padding()
                                .presentationCompactAdaptation(.popover)
                        }
                }
                ForEach(scoreItems.indices, id: \.self) { index in
                    let item = scoreItems[index]
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(item.0); Spacer(minLength: 8); Text(item.1) }
                            .font(.subheadline)
                        if let value = GradeDetailDisplay.percentScore(item.1) {
                            ProgressView(value: value, total: 100).tint(.accentColor)
                                .accessibilityHidden(true)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
    }
    @ViewBuilder private var historySection: some View {
        if history.count > 1 {
            section {
                Text("历次成绩").font(.headline)
                Text("仅显示已加载学期的同课程编号记录，不代表完整修读历史。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let delta = GradeHistory.numericChange(history) {
                    Text("已加载记录首末成绩变化：\(delta)").font(.subheadline)
                }
                ForEach(Array(history.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 4) {
                            Circle().frame(width: 7, height: 7)
                            if index < history.count - 1 { Rectangle().frame(width: 1, height: 28) }
                        }
                        .foregroundStyle(.secondary.opacity(0.6))
                        .padding(.top, 6)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(displayScore(item.score))\(item.id == grade.id && item.termID == grade.termID ? " · 当前记录" : "")").font(.headline)
                            Text([item.originalTerm ?? snapshot?.terms.first(where: { $0.id == item.termID })?.displayName,
                                  item.retakeTerm, item.examType].compactMap { $0 }.map(GradeDetailDisplay.term).joined(separator: " · "))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
    }
    private var teachingSection: some View { section { Text("教学信息").font(.headline); teaching } }
    @ViewBuilder private var archive: some View {
        if !archiveItems.isEmpty {
            section {
                Button {
                    if reduceMotion { archiveExpanded.toggle() }
                    else { withAnimation(.easeInOut(duration: 0.2)) { archiveExpanded.toggle() } }
                } label: {
                    HStack { Text("课程档案").font(.headline); Spacer(); Image(systemName: archiveExpanded ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)) }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(archiveExpanded ? "已展开" : "已折叠")
                if archiveExpanded {
                    ForEach(archiveItems.indices, id: \.self) { index in
                        LabeledContent(archiveItems[index].0, value: archiveItems[index].1)
                    }
                }
            }
        }
    }
    private func displayScore(_ score: String?) -> String {
        guard let score, !score.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "未公布" }
        return score
    }
    private var archiveItems: [(String, String)] {
        [("课程编号", grade.courseCode.isEmpty ? nil : grade.courseCode), ("课程性质", grade.courseType),
         ("课程属性", grade.courseAttribute), ("通选类别", grade.electiveCategory), ("计划内课程", grade.plannedCourse),
         ("原开课学期", grade.originalTerm), ("补重学期", grade.retakeTerm), ("考试性质", grade.examType),
         ("成绩有效性", grade.validity), ("成绩标识", grade.gradeLabel)].compactMap { key, value in
            guard let value, !value.isEmpty else { return nil }; return (key, value)
        }
    }
    @ViewBuilder private var teaching: some View {
        switch phase {
        case .idle, .loading: ProgressView("正在读取教学信息")
        case .unsupported: Text("当前服务器暂不支持教学信息查询。")
        case .failed(let message):
            Text("教学信息读取失败：\(message)")
            Button("重试", action: retry)
        case .loaded(let results):
            if let item = GradeAssociationLookup.find(results, gradeID: grade.id, termID: grade.termID) {
                association(item)
            } else { Text("未获取到此成绩的教学关联，请刷新后重试。"); Button("重试", action: retry) }
        }
    }
    @ViewBuilder private func association(_ item: GradeAssociation) -> some View {
        switch item.status {
        case "candidate", "verified":
            if let teachingTerm = item.teachingTerm, teachingTerm != term {
                LabeledContent("候选教学学期", value: GradeDetailDisplay.term(teachingTerm))
            }
            ForEach(Array(item.candidates.enumerated()), id: \.offset) { _, candidate in
                let teachers = GradeDetailDisplay.teacherPresentations(candidate.rules)
                if !teachers.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(teachers.enumerated()), id: \.offset) { _, teacher in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(teacher.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                    if let title = teacher.title {
                                        Text(title).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.fixedSize(horizontal: false, vertical: true)
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
                if let label = candidate.classLabel {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("教学班").font(.caption).foregroundStyle(.secondary)
                        Text(label).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !candidate.rules.isEmpty {
                    DisclosureGroup("查看教学安排（\(candidate.rules.count)）") {
                        ForEach(candidate.rules) { rule in
                            VStack(alignment: .leading, spacing: 4) {
                                if let teacher = rule.teacherRaw { Text(teacher) }
                                if let room = rule.classroom { Text(room) }
                                if let weekday = rule.weekday, let start = rule.startPeriod, let end = rule.endPeriod {
                                    Text("星期\(weekday) · 第 \(start)–\(end) 节")
                                }
                                if let weeks = rule.weekExpression { Text(weeks) }
                            }.font(.subheadline).padding(.vertical, 4)
                        }
                    }
                }
                ForEach(candidate.notes) { note in Text(note.rawText).font(.subheadline) }
            }
            Text(item.status == "candidate" ? "根据历史课表匹配，仅供参考" : "已验证教学关联")
                .font(.footnote).foregroundStyle(.secondary)
        case "ambiguous": Text("存在多个可能的教学安排，暂无法确认。")
        case "unmatched": Text("未找到对应教学安排。")
        case "unavailable": Text("暂无可用历史课表关联信息。")
        default: Text("教学关联状态暂无法识别，请更新应用后重试。")
        }
    }
    private func section<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

enum GradeDetailDisplay {
    static func useTwoColumns(width: CGFloat, accessibilitySize: Bool) -> Bool {
        width >= 760 && !accessibilitySize
    }
    static func term(_ value: String) -> String {
        let parts = value.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 4,
              Int(parts[0]) != nil, Int(parts[1]) != nil, ["1", "2"].contains(String(parts[2])) else { return value }
        return "\(parts[0])–\(parts[1]) 学年 · 第 \(parts[2]) 学期"
    }
    static func percentScore(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let number = Double(trimmed), number.isFinite, (0...100).contains(number) else { return nil }
        return number
    }
    struct TeacherPresentation: Equatable {
        let name: String
        let title: String?
    }
    static func teacherPresentations(_ rules: [GradeAssociationRule]) -> [TeacherPresentation] {
        var seen = Set<String>()
        return rules.flatMap { rule -> [(String, TeacherPresentation)] in
            if let details = rule.teacherDetails, !details.isEmpty {
                return details.compactMap { detail in
                    let raw = detail.raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    let name = detail.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = detail.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let displayName = (name?.isEmpty == false ? name : nil) ?? raw
                    guard !displayName.isEmpty else { return nil }
                    let displayTitle = name?.isEmpty == false && title?.isEmpty == false ? title : nil
                    return (raw.isEmpty ? displayName : raw, TeacherPresentation(name: displayName, title: displayTitle))
                }
            }
            guard let raw = rule.teacherRaw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return [] }
            return [(raw, TeacherPresentation(name: raw, title: nil))]
        }.filter { seen.insert($0.0).inserted }.map { $0.1 }
    }
    static func teachers(_ rules: [GradeAssociationRule]) -> [String] {
        var seen = Set<String>()
        return rules.flatMap { rule -> [String] in
            if let details = rule.teacherDetails, !details.isEmpty { return details.map(\.raw) }
            return rule.teacherRaw.map { [$0] } ?? []
        }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
         .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
enum GradeHistory {
    static func records(for grade: GradeRecord, snapshot: AnalysisSnapshot?) -> [GradeRecord] {
        records(for: grade, all: snapshot?.byTerm.values.flatMap(\.grades) ?? [])
    }

    static func records(for grade: GradeRecord, all: [GradeRecord]) -> [GradeRecord] {
        guard !grade.courseCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return all.filter { $0.courseCode == grade.courseCode }
            .sorted { ($0.termID, $0.id) < ($1.termID, $1.id) }
    }

    static func numericChange(_ records: [GradeRecord]) -> String? {
        guard records.count > 1 else { return nil }
        var entries: [(String, NSDecimalNumber)] = []
        for record in records {
            let exam = record.examType ?? ""
            let term: String?
            if exam.contains("重修") || exam.contains("补考") {
                term = record.retakeTerm
            } else if exam.contains("正常") {
                term = record.originalTerm
            } else {
                return nil
            }
            guard let term, term.range(of: #"^20\d{2}-20\d{2}-[12]$"#, options: .regularExpression) != nil,
                  let score = record.score,
                  score.range(of: #"^[+-]?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil else { return nil }
            entries.append((term, NSDecimalNumber(string: score, locale: Locale(identifier: "en_US_POSIX"))))
        }
        guard Set(entries.map { $0.0 }).count == entries.count else { return nil }
        entries.sort { $0.0 < $1.0 }
        return entries[entries.count - 1].1.subtracting(entries[0].1).stringValue
    }
}
