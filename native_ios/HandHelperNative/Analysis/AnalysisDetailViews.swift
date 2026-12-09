import SwiftUI

/// The same page-owned backdrop used on the analysis home screen, scoped to
/// each visible destination so covered pages stop sampling their backdrop.
struct AnalysisDetailTopEdge: ViewModifier {
    let active: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var available = false

    @ViewBuilder private func systemEdge(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(available && active && visible && scenePhase == .active, for: .top)
        } else {
            content
        }
    }

    func body(content: Content) -> some View {
        systemEdge(content)
            .overlay(alignment: .top) {
                SharedTopEdgeEffect(active: active && visible && scenePhase == .active,
                                    color: UIColor.systemGroupedBackground.withAlphaComponent(0.85)) { value in
                    available = value
                }
                .frame(height: 0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .onAppear { visible = true }
            .onDisappear { visible = false }
    }
}

@MainActor
struct GradeDetailView: View {
    let grade: GradeRecord
    let focusTitle: Bool
    let onClose: () -> Void
    var glassHeader = false
    var showsCloseButton = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: 4, height: 26)
                    .accessibilityHidden(true)
                Text(grade.courseName)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityFocused($titleFocused)
                Spacer(minLength: 0)
                if showsCloseButton {
                    GlassCloseButton(accessibilityLabel: "关闭成绩详情", diameter: 44,
                                     onDarkBackground: false, action: onClose)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 14) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 10) { scores }
                    } else {
                        HStack(alignment: .top, spacing: 8) { scores }
                    }
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 12) {
                    detail("学分 / 绩点", "\(grade.credits.map { String($0) } ?? "—") / \(grade.gradePoint.map { String($0) } ?? "—")", symbol: "graduationcap")
                    detail("课程性质", grade.courseType ?? "未提供", symbol: "books.vertical")
                    detail("考试性质", grade.examType ?? "未提供", symbol: "doc.text")
                    detail("补考 / 重修", "\(grade.makeupFlag ? "补考" : "否") / \(grade.retakeFlag ? "重修" : "否")", symbol: "arrow.clockwise")
                    if !grade.courseCode.isEmpty {
                        detail("课程代码", grade.courseCode, symbol: "number", secondary: true)
                    }
                    if let weighted = grade.weightedGradePoint {
                        detail("加权绩点", String(weighted), symbol: "chart.bar", secondary: true)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, glassHeader ? 14 : 0)
            .padding(.bottom, 20)
            .background {
                if glassHeader {
                    Color(uiColor: .systemGroupedBackground).opacity(0.94)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .onChange(of: focusTitle) { _, value in titleFocused = value }
    }

    @ViewBuilder
    private var scores: some View {
        score("总评成绩", grade.score ?? "未公布", emphasized: true)
        score("期末成绩", grade.finalExamScore ?? "未提供")
        score("平时成绩", grade.usualScore ?? "未提供")
    }

    private func score(_ title: String, _ value: String, emphasized: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(emphasized ? .title3.weight(.bold) : .body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ label: String, _ value: String, symbol: String,
                        secondary: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).foregroundStyle(secondary ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

struct AnalysisReportRoute: Identifiable {
    enum Origin: Equatable {
        case freshGeneration
        case snapshotCache
        case history

        var displayName: String {
            switch self {
            case .freshGeneration: "实时生成"
            case .snapshotCache: "成绩快照缓存"
            case .history: "历史记录"
            }
        }

        var systemImage: String {
            switch self {
            case .freshGeneration: "sparkles"
            case .snapshotCache: "tray.full"
            case .history: "clock.arrow.circlepath"
            }
        }
    }

    let id = UUID()
    let analysis: GradeAIAnalysis
    let origin: Origin
}

enum AnalysisHistoryPresentation {
    static func sorted(_ reports: [GradeAIAnalysis]) -> [GradeAIAnalysis] {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        return reports.sorted {
            let left = fractional.date(from: $0.createdAt) ?? standard.date(from: $0.createdAt)
            let right = fractional.date(from: $1.createdAt) ?? standard.date(from: $1.createdAt)
            switch (left, right) {
            case let (a?, b?): return a == b ? ($0.id ?? 0) > ($1.id ?? 0) : a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.createdAt > $1.createdAt
            }
        }
    }
}

struct AnalysisHistoryView: View {
    let snapshot: AnalysisSnapshot?
    let selectedTermID: Int?
    var edgeActive = true
    let open: (GradeAIAnalysis) -> Void
    let deleting: Bool
    let authenticationRevision: Int
    let clear: (Int?, Int, @escaping (String?) -> Void) -> Void
    @State private var allTerms = false
    @State private var pendingTermID: Int?
    @State private var pendingAllTerms = false
    @State private var pendingRevision = -1
    @State private var showingConfirmation = false
    @State private var deletionError: String?

    var body: some View {
        List {
            Picker("报告范围", selection: $allTerms) {
                Text("本学期").tag(false)
                Text("全部学期").tag(true)
            }.pickerStyle(.segmented)
            ForEach(snapshot?.terms ?? [], id: \.id) { term in
                if allTerms || term.id == selectedTermID {
                    let reports = AnalysisHistoryPresentation.sorted(snapshot?.byTerm[term.id]?.history ?? [])
                    if !reports.isEmpty {
                        Section(allTerms ? term.displayName : "历史报告") {
                            ForEach(Array(reports.enumerated()), id: \.offset) { index, report in
                                Button { open(report) } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text("AI 成绩分析 · \(report.model)")
                                                if index == 0 { Text("最新").font(.caption).foregroundStyle(.secondary) }
                                            }
                                            Text(AnalysisReportPresentation.displayTime(report.createdAt))
                                                .font(.footnote).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            if !(snapshot?.terms ?? []).contains(where: { term in
                (allTerms || term.id == selectedTermID) && !(snapshot?.byTerm[term.id]?.history ?? []).isEmpty
            }) {
                Text("暂无历史分析报告").foregroundStyle(.secondary)
            }
        }
        .modifier(AnalysisDetailTopEdge(active: edgeActive))
        .navigationTitle("历史 AI 分析")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    guard let selectedTermID else { return }
                    pendingTermID = selectedTermID
                    pendingAllTerms = allTerms
                    pendingRevision = authenticationRevision
                    showingConfirmation = true
                } label: {
                    Image(systemName: "trash").foregroundStyle(.red)
                }
                .accessibilityLabel("清除历史 AI 分析")
                .disabled(deleting || selectedTermID == nil)
            }
        }
        .confirmationDialog("清除历史 AI 分析？", isPresented: $showingConfirmation, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                guard let captured = pendingTermID, captured == selectedTermID,
                      pendingRevision == authenticationRevision else {
                    deletionError = "账号或学期已变化，请重新确认"
                    return
                }
                clear(pendingAllTerms ? nil : captured, captured) { deletionError = $0 }
            }
        } message: {
            Text(pendingAllTerms ? "将清除所有学期的 AI 分析报告，此操作不可撤销，不会删除课程成绩。" :
                 "将清除本学期的 AI 分析报告，此操作不可撤销，不会删除课程成绩。")
        }
        .alert("清除失败", isPresented: Binding(get: { deletionError != nil },
                                                 set: { if !$0 { deletionError = nil } })) {
            Button("好", role: .cancel) { deletionError = nil }
        } message: { Text(deletionError ?? "") }
    }
}

struct AnalysisReportBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case heading
        case paragraph
        case bullet
        case spacer
    }

    let id: Int
    let kind: Kind
    let text: String
}

struct AnalysisReportRenderedBlock: Identifiable {
    let id: Int
    let kind: AnalysisReportBlock.Kind
    let text: AttributedString
}

enum AnalysisReportPresentation {
    static func blocks(from content: String) -> [AnalysisReportBlock] {
        var blocks: [AnalysisReportBlock] = []
        var paragraphLines: [String] = []

        func append(_ kind: AnalysisReportBlock.Kind, _ text: String = "") {
            blocks.append(AnalysisReportBlock(id: blocks.count, kind: kind, text: text))
        }

        func finishParagraph() {
            guard !paragraphLines.isEmpty else { return }
            append(.paragraph, paragraphLines.joined(separator: "\n"))
            paragraphLines.removeAll(keepingCapacity: true)
        }

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                finishParagraph()
                if !blocks.isEmpty, blocks.last?.kind != .spacer { append(.spacer) }
            } else if trimmed.hasPrefix("## ") {
                finishParagraph()
                append(.heading, String(trimmed.dropFirst(3)))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                finishParagraph()
                append(.bullet, String(trimmed.dropFirst(2)))
            } else {
                paragraphLines.append(line)
            }
        }
        finishParagraph()
        if blocks.last?.kind == .spacer { blocks.removeLast() }
        return blocks
    }

    static func attributedText(_ text: String) -> AttributedString {
        attributedText(text) { value in
            try AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        }
    }

    static func attributedText(
        _ text: String,
        parser: (String) throws -> AttributedString
    ) -> AttributedString {
        (try? parser(text)) ?? AttributedString(text)
    }

    static func renderedBlocks(from content: String) -> [AnalysisReportRenderedBlock] {
        blocks(from: content).map { block in
            AnalysisReportRenderedBlock(
                id: block.id,
                kind: block.kind,
                text: block.kind == .spacer ? AttributedString("") : attributedText(block.text)
            )
        }
    }

    static func displayTime(_ rawValue: String) -> String {
        let normalized = rawValue.replacingOccurrences(of: "T", with: " ")
        guard let fractionalStart = normalized.firstIndex(of: ".") else { return normalized }
        var fractionalEnd = normalized.index(after: fractionalStart)
        while fractionalEnd < normalized.endIndex, normalized[fractionalEnd].isNumber {
            fractionalEnd = normalized.index(after: fractionalEnd)
        }
        return String(normalized[..<fractionalStart]) + String(normalized[fractionalEnd...])
    }
}

@MainActor
struct GradeAIReportView: View {
    let analysis: GradeAIAnalysis
    let origin: AnalysisReportRoute.Origin
    let edgeActive: Bool
    let onRegenerate: () -> Void
    let canRegenerate: Bool
    private let reportBlocks: [AnalysisReportRenderedBlock]
    private let displayTime: String

    init(
        analysis: GradeAIAnalysis,
        origin: AnalysisReportRoute.Origin,
        edgeActive: Bool = true,
        canRegenerate: Bool = true,
        onRegenerate: @escaping () -> Void
    ) {
        self.analysis = analysis
        self.origin = origin
        self.edgeActive = edgeActive
        self.canRegenerate = canRegenerate
        self.onRegenerate = onRegenerate
        reportBlocks = AnalysisReportPresentation.renderedBlocks(from: analysis.content)
        displayTime = AnalysisReportPresentation.displayTime(analysis.createdAt)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    metadataCard
                    Button(action: onRegenerate) {
                        Label("重新生成", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHint("基于当前成绩重新发起 AI 分析")
                    .disabled(!canRegenerate)
                    Divider()
                    reportContent
                }
                .padding(20)
            }
            .modifier(AnalysisDetailTopEdge(active: edgeActive))
            .navigationTitle("分析结果")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("AI 成绩分析", systemImage: "sparkles")
                .font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    metadataItem("模型", value: analysis.model)
                    metadataItem("服务提供方", value: analysis.provider)
                }
                VStack(alignment: .leading, spacing: 10) {
                    metadataItem("模型", value: analysis.model)
                    metadataItem("服务提供方", value: analysis.provider)
                }
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Label(origin.displayName, systemImage: origin.systemImage)
                    Spacer(minLength: 8)
                    Text(displayTime).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Label(origin.displayName, systemImage: origin.systemImage)
                    Label(displayTime, systemImage: "calendar")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func metadataItem(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var reportContent: some View {
        ForEach(reportBlocks) { block in
            switch block.kind {
            case .heading:
                Text(block.text)
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            case .paragraph:
                Text(block.text)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            case .bullet:
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 5))
                        .foregroundStyle(.secondary)
                    Text(block.text)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .spacer:
                Color.clear.frame(height: 4).accessibilityHidden(true)
            }
        }
    }
}
