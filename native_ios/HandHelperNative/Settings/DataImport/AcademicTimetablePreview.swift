import SwiftUI

struct AcademicTimetablePreview: View {
    @ObservedObject var state: AppState
    let preview: AcademicTimetablePage
    let finished: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var startDate = Date()
    @State private var knownStartDate = false
    @State private var termsLoaded = false
    @State private var confirmingImport = false
    @State private var importing = false
    @State private var dateConfirmed = false

    private var validMonday: Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.component(.weekday, from: startDate) == 2
    }

    var body: some View {
        NavigationStack {
            List {
                Section("学期") { Text(preview.term) }
                Section("导入概况") {
                    LabeledContent("课程", value: "\(Set(preview.entries.map(\.name)).count) 门")
                    LabeledContent("排课规则", value: "\(preview.entries.count) 条")
                    DatePicker("首周周一", selection: $startDate, displayedComponents: .date)
                        .environment(\.timeZone, TimeZone(identifier: "Asia/Shanghai")!)
                        .disabled(knownStartDate || !termsLoaded || importing)
                        .onChange(of: startDate) { _, _ in dateConfirmed = false }
                    if !knownStartDate {
                        Toggle("已核对首周日期", isOn: $dateConfirmed).disabled(!validMonday)
                        if !validMonday { Text("请选择学期第一周的周一。").font(.footnote) }
                    }
                }
                Section("课表单元格") {
                    ForEach(preview.entries) { entry in
                        VStack(alignment: .leading) {
                            Text("星期\(entry.weekday)").font(.headline)
                            Text(entry.name)
                            Text("第\(entry.startPeriod)–\(entry.endPeriod)节 · \(entry.weeks.map(String.init).joined(separator: ","))周")
                                .font(.footnote)
                            if let teacher = entry.teacher { Text(teacher).font(.footnote) }
                            if let classroom = entry.classroom { Text(classroom).font(.footnote) }
                            if let classLabel = entry.classLabel { Text(classLabel).font(.footnote) }
                        }
                    }
                }
                if !preview.notes.isEmpty { Section("备注") { ForEach(preview.notes, id: \.self) { Text($0) } } }
                Section {
                    Text("导入会保留手动课程；如果与已有排课存在无法区分的重复，导入会停止并提示核对。")
                    Button("确认导入") { confirmingImport = true }
                        .disabled(!termsLoaded || importing || preview.entries.isEmpty || !validMonday || !(knownStartDate || dateConfirmed))
                }
            }
            .navigationTitle("课表预览")
            .toolbar { Button("关闭") { dismiss() }.disabled(importing) }
            .task { await loadTerm(preview.term) }
            .alert("无法读取学期配置", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("重试") { Task { await loadTerm(preview.term) } }
                Button("关闭", role: .cancel) { dismiss() }
            } message: { Text(failure ?? "") }
            .confirmationDialog("确认导入此学期课表？", isPresented: $confirmingImport) {
                Button("导入") { Task { await importTimetable(preview) } }
                Button("取消", role: .cancel) { }
            } message: { Text("将上传预览中的课程数据，不会上传教务网页或登录信息。") }
        }
        .interactiveDismissDisabled(importing)
    }

    private func loadTerm(_ term: String) async {
        termsLoaded = false
        do {
            let terms: [TermInfo] = try await state.api.request("GET", path: "/api/v1/terms", body: nil,
                                                                preserveSessionOnPasswordError: false)
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            formatter.dateFormat = "yyyy-MM-dd"
            if let value = terms.first(where: { $0.sourceTermID == term })?.startDate,
               let date = formatter.date(from: value) {
                startDate = date
                knownStartDate = true
            } else { knownStartDate = false }
            termsLoaded = true
        } catch { failure = "无法读取学期配置：\(error.localizedDescription)" }
    }

    private func importTimetable(_ preview: AcademicTimetablePage) async {
        struct Payload: Encodable {
            let term: String; let week: String; let entries: [AcademicTimetableEntry]
            let notes: [String]; let startDate: String
        }
        guard !importing, termsLoaded, validMonday, knownStartDate || dateConfirmed else { return }
        let revision = state.authenticationRevision
        guard (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        formatter.dateFormat = "yyyy-MM-dd"
        let payload = Payload(term: preview.term, week: preview.week, entries: preview.entries,
                              notes: preview.notes, startDate: formatter.string(from: startDate))
        guard let data = try? JSONEncoder().encode(payload),
              let id = try? state.beginTimetableImport(revision: revision) else { return }
        importing = true
        defer { importing = false }
        do {
            let result: TimetableImportResult = try await state.api.request("POST", path: "/api/v1/timetable/import-portal",
                                                                            body: data, preserveSessionOnPasswordError: false)
            state.acceptTimetableImport(result, id: id)
            finished()
        } catch {
            state.markTimetableImportUnconfirmed("导入结果尚不明确，请先核实后再重试。\n\(error.localizedDescription)", id: id)
            finished()
        }
    }
}
