import SwiftUI
import UIKit

enum AnalysisWideLayout {
    static func enabled(viewport: CGSize, contentWidth: CGFloat, isIPad: Bool,
                        usesLargeText: Bool, minimumWidth: CGFloat) -> Bool {
        isIPad && !usesLargeText && viewport.width.isFinite && viewport.height.isFinite &&
        viewport.height > 0 && viewport.width > viewport.height &&
        contentWidth.isFinite && contentWidth >= minimumWidth
    }

    static let overviewMinimumWidth: CGFloat = 760
    static let tableMinimumWidth: CGFloat = 850
}

enum GradeCardLayout {
    static let spacing: CGFloat = 12
    private static let minimumCardWidth: CGFloat = 240

    static func columns(viewport: CGSize, contentWidth: CGFloat, usesLargeText: Bool) -> Int {
        guard viewport.width.isFinite, viewport.height.isFinite, viewport.height > 0,
              contentWidth.isFinite, !usesLargeText else { return 1 }
        if viewport.width > viewport.height && contentWidth >= minimumCardWidth * 3 + spacing * 2 { return 3 }
        if contentWidth >= minimumCardWidth * 2 + spacing { return 2 }
        return 1
    }
}

private struct AnalysisTopScrollEdge: ViewModifier {
    var customActive = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(customActive, for: .top)
        } else {
            content
        }
    }
}

@MainActor
struct AnalysisView: View {
    @ObservedObject private var state: AppState
    @StateObject private var model: AnalysisViewModel
    @StateObject private var associations: GradeAssociationStore
    @ObservedObject private var gradeDetail: GradeDetailCoordinator
    private let timetableDetail: TimetableCourseDetailCoordinator
    private let deleteConfirmation: DestructiveConfirmationCoordinator
    @State private var reportRoute: AnalysisReportRoute?
    @State private var historyOpen = false
    @State private var deleteTermID: Int?
    @State private var wallpaperImage: UIImage?
    @State private var viewportSize: CGSize = .zero
    @Namespace private var gradeZoomNamespace
    @State private var presentedGrade: GradeDetailRoute?
    @State private var customTopEdgeAvailable = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var gradeTitleMinimumHeight: CGFloat = 42
    @ScaledMetric(relativeTo: .body) private var gradeRowMinimumHeight: CGFloat = 90
    @ScaledMetric(relativeTo: .title2) private var gradeScoreColumnWidth: CGFloat = 82

    private func usesWideLayout(minimumWidth: CGFloat) -> Bool {
        AnalysisWideLayout.enabled(viewport: viewportSize, contentWidth: max(0, viewportSize.width - 32),
                                   isIPad: UIDevice.current.userInterfaceIdiom == .pad,
                                   usesLargeText: dynamicTypeSize >= .xxxLarge, minimumWidth: minimumWidth)
    }

    init(state: AppState, gradeDetail: GradeDetailCoordinator,
         timetableDetail: TimetableCourseDetailCoordinator,
         deleteConfirmation: DestructiveConfirmationCoordinator) {
        self.state = state
        self.gradeDetail = gradeDetail
        self.timetableDetail = timetableDetail
        self.deleteConfirmation = deleteConfirmation
        _model = StateObject(wrappedValue: AnalysisViewModel(state: state))
        _associations = StateObject(wrappedValue: GradeAssociationStore(state: state))
    }

    var body: some View {
        NavigationStack {
            analysisRoot
        }
    }

    private var analysisRoot: some View {
        analysisLifecycle
            .navigationDestination(item: gradeNavigationBinding, destination: gradeNavigationDestination)
            .navigationDestination(isPresented: $historyOpen) { analysisHistory }
            .sheet(item: $reportRoute) { route in
                GradeAIReportView(analysis: route.analysis, origin: route.origin,
                                  edgeActive: state.selectedTab == .analysis,
                                  canRegenerate: route.analysis.termID == model.selectedTermID) {
                    guard route.analysis.termID == model.selectedTermID,
                          state.canAccessPrivateData else { return }
                    reportRoute = nil
                    model.generateAnalysis(force: true) { showReport($0, origin: .freshGeneration) }
                }
            }
    }

    private var analysisContent: some View {
            ZStack {
                if let wallpaperImage, !reduceTransparency, contrast != .increased {
                    GeometryReader { proxy in
                        Image(uiImage: wallpaperImage).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    }
                    .ignoresSafeArea()
                    Color(uiColor: colorScheme == .dark ? .black : .systemBackground)
                        .opacity(colorScheme == .dark ? 0.34 : 0.24)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                } else {
                    Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                    #if GRADE_ZOOM_PROTOTYPE
                    GradeZoomPrototypeView(state: state)
                    #endif
                    Text("成绩分析")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    if model.offline, model.snapshot != nil {
                        Label("当前离线，显示本机缓存的成绩", systemImage: "wifi.slash")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let error = model.errorMessage, model.snapshot != nil {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.selectedTerm != nil {
                        overview
                        aiSection
                        gradesSection
                    } else if model.loading {
                        ProgressView("正在读取成绩")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        ContentUnavailableView(model.snapshot == nil ? "成绩暂不可用" : "暂无学期",
                                               systemImage: "chart.bar",
                                               description: Text(model.errorMessage ?? "请检查网络后重试。"))
                        Button("重试") { model.refresh() }.frame(maxWidth: .infinity)
                    }
                    }
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
                }
                // Allow content to pass behind the page-owned top backdrop as it
                // scrolls beyond the viewport, instead of clipping at its edge.
                .scrollClipDisabled()
                .modifier(AnalysisTopScrollEdge(customActive: customTopEdgeAvailable && state.selectedTab == .analysis))
                .overlay(alignment: .top) {
                    SharedTopEdgeEffect(active: state.selectedTab == .analysis && presentedGrade == nil && !historyOpen && reportRoute == nil && scenePhase == .active,
                                        color: UIColor.systemGroupedBackground.withAlphaComponent(0.85),
                                        belowAnchor: 0) { available in
                        customTopEdgeAvailable = available
                    }
                    .frame(height: 0).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                UIDevice.current.userInterfaceIdiom == .pad ? proxy.size : .zero
            } action: { size in
                viewportSize = size
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { termPicker }
                ToolbarItem(placement: .topBarTrailing) {
                    analysisActions
                }
            }
    }

    private var analysisLifecycle: some View {
        analysisContent
            .task { loadWallpaper(); model.loadIfNeeded() }
            .onChange(of: state.selectedTab) { _, tab in
                if tab == .analysis {
                    model.visibilityDidChange(true)
                } else {
                    model.visibilityDidChange(false)
                }
            }
            .onChange(of: state.authenticationRevision) { _, _ in
                gradeDetail.clear()
                historyOpen = false
                reportRoute = nil
                deleteTermID = nil
                wallpaperImage = nil
                model.authenticationDidChange()
                if state.selectedTab == .analysis { loadWallpaper() }
            }
            .onChange(of: state.analysisWallpaperVersion) { _, _ in loadWallpaper() }
            .onChange(of: scenePhase) { _, phase in
                model.visibilityDidChange(phase == .active && state.selectedTab == .analysis)
            }
            .onChange(of: model.selectedTermID) { _, _ in
                gradeDetail.clear()
                reportRoute = nil
                historyOpen = false
                deleteTermID = nil
                if deleteConfirmation.request?.kind == .grades { deleteConfirmation.clear() }
            }
            .onChange(of: model.snapshot) { _, _ in
                validateGradeDetail()
                if deleteTermID != nil, model.selectedData?.grades.isEmpty != false {
                    self.deleteTermID = nil
                    if deleteConfirmation.request?.kind == .grades { deleteConfirmation.clear() }
                }
            }
            .modifier(GradeAssociationInvalidation(state: state, model: model,
                                                   detail: gradeDetail, store: associations))
            .onChange(of: gradeDetail.route?.id) { _, id in
                if id == nil { presentedGrade = nil }
            }
    }

    private func loadWallpaper() {
        guard state.canAccessPrivateData else { wallpaperImage = nil; return }
        let store = WallpaperStore(session: state.sessionStore, account: state.verifiedAccount,
                                   kind: .analysis)
        wallpaperImage = (try? store.load()).flatMap(UIImage.init(data:))
    }

    private func openGradeDetail(_ grade: GradeRecord) {
        guard state.selectedTab == .analysis, state.canAccessPrivateData,
              presentedGrade == nil,
              reportRoute == nil, !historyOpen, deleteTermID == nil,
              !timetableDetail.isPresenting,
              let termID = model.selectedTermID, grade.termID == termID,
              model.selectedData?.grades.first(where: { $0.id == grade.id }) == grade,
              let owner = try? state.requireCurrentAccount(revision: state.authenticationRevision)
        else { return }
        let context = GradeDetailContext(owner: owner,
            authenticationRevision: state.authenticationRevision,
            termID: termID, gradeID: grade.id)
        if gradeDetail.open(grade: grade, context: context) {
            guard let route = gradeDetail.route else { return }
            presentedGrade = route
            AppHaptics.trigger(.detailOpened)
        }
    }

    private var gradeNavigationBinding: Binding<GradeDetailRoute?> {
        Binding(get: { presentedGrade }, set: { newValue in
            let previousID = presentedGrade?.id
            presentedGrade = newValue
            if newValue == nil, let previousID {
                gradeDetail.navigationDidDismiss(id: previousID)
            }
        })
    }

    @ViewBuilder
    private func gradeNavigationDestination(_ route: GradeDetailRoute) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            gradeDestination(route)
                .navigationTransition(.zoom(sourceID: GradeZoomSourceID(grade: route.grade),
                                            in: gradeZoomNamespace))
        } else {
            gradeDestination(route)
        }
    }

    private func gradeDestination(_ route: GradeDetailRoute) -> some View {
        ScrollView {
            GradeExpandedContent(grade: route.grade, snapshot: model.snapshot,
                                 phase: associations.phases[route.context.termID] ?? .idle,
                                 retry: { associations.load(termID: route.context.termID, force: true) })
                .frame(maxWidth: 1060)
                .frame(maxWidth: .infinity)
        }
        .modifier(AnalysisDetailTopEdge(active: state.selectedTab == .analysis && reportRoute == nil))
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("成绩详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            gradeDetail.markOpen(id: route.id)
            associations.load(termID: route.context.termID)
        }
    }

    private func validateGradeDetail() {
        guard let route = gradeDetail.route else { return }
        let owner = try? state.requireCurrentAccount(revision: state.authenticationRevision)
        let grade = model.selectedData?.grades.first(where: { $0.id == route.context.gradeID })
        gradeDetail.invalidate(owner: owner, authenticationRevision: state.authenticationRevision,
                               termID: model.selectedTermID, grade: grade)
    }

    private var currentAnalysisOrigin: AnalysisReportRoute.Origin {
        model.analysisJob?.cached == true ? .snapshotCache : .freshGeneration
    }

    private func showReport(
        _ analysis: GradeAIAnalysis,
        origin: AnalysisReportRoute.Origin
    ) {
        guard !gradeDetail.isPresenting, reportRoute == nil, deleteTermID == nil,
              state.selectedTab == .analysis, state.canAccessPrivateData else { return }
        reportRoute = AnalysisReportRoute(analysis: analysis, origin: origin)
    }

    private func confirmGradeDeletion() {
        guard !gradeDetail.isPresenting, reportRoute == nil, !model.deleting,
              !model.refreshing, !model.analyzing, !model.offline,
              model.selectedData?.grades.isEmpty == false,
              let termID = model.selectedTermID,
              let owner = try? state.requireCurrentAccount(revision: state.authenticationRevision)
        else { return }
        let revision = state.authenticationRevision
        deleteTermID = termID
        if !deleteConfirmation.present(.grades, confirm: {
            guard deleteTermID == termID,
                  model.selectedTermID == termID,
                  (try? state.requireCurrentAccount(revision: revision)) == owner else {
                deleteTermID = nil
                return
            }
            deleteTermID = nil
            model.deleteSelectedTerm(termID)
        }, cancel: {
            if deleteTermID == termID { deleteTermID = nil }
        }) {
            deleteTermID = nil
        }
    }

    private var analysisActions: some View {
        Menu {
            Button {
                model.generateAnalysis { showReport($0, origin: currentAnalysisOrigin) }
            } label: {
                Label(model.analyzing ? "正在分析本学期成绩" : "发起 AI 成绩分析", systemImage: "sparkles")
            }
            .disabled(model.analyzing || model.recoveringAnalysisJob ||
                      model.analysisJob?.status.isActive == true || model.analysisJobNeedsManualAttention ||
                      model.refreshing || model.offline ||
                      model.selectedData?.grades.isEmpty != false || !state.canAccessPrivateData)
            Button { model.refresh() } label: {
                Label(model.refreshing ? "正在刷新成绩" : "刷新全部学期成绩", systemImage: "arrow.clockwise")
            }
            .disabled(model.refreshing || !state.canAccessPrivateData)
            Divider()
            Button(role: .destructive) { confirmGradeDeletion() } label: {
                Label("删除本学期成绩", systemImage: "trash")
            }
            .disabled(model.selectedData?.grades.isEmpty != false || model.offline ||
                      model.deleting || model.refreshing || model.analyzing || !state.canAccessPrivateData)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("成绩分析操作")
    }

    private var termPicker: some View {
        Menu {
            ForEach(model.snapshot?.terms ?? [], id: \.id) { term in
                Button {
                    model.selectTerm(term.id)
                } label: {
                    if term.id == model.selectedTermID { Label(term.displayName, systemImage: "checkmark") }
                    else { Text(term.displayName) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.selectedTerm?.sourceTermID ?? "选择学期").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
        }
        .disabled(model.snapshot?.terms.isEmpty ?? true)
        .accessibilityLabel("选择学期，当前\(model.selectedTerm?.displayName ?? "无")")
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("成绩概览").font(.title3.weight(.semibold))
            let summary = model.selectedData?.summary
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                    count: usesWideLayout(minimumWidth: AnalysisWideLayout.overviewMinimumWidth) ? 4 : 2), spacing: 10) {
                metric("已获学分", summary?.earnedCredits.map { String($0) } ?? "—", symbol: "graduationcap")
                metric("平均成绩", summary?.averageScore.map { String(format: "%.1f", $0) } ?? "—", symbol: "number")
                metric("绩点", summary?.gpa.map { String(format: "%.2f", $0) } ?? "—", symbol: "chart.bar")
                metric("不及格", summary.map { String($0.failedCourses) } ?? "—", symbol: "exclamationmark.circle")
            }
            if let note = summary?.gpaNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func metric(_ title: String, _ value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.system(.title2, design: .rounded, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var latestReport: GradeAIAnalysis? {
        let reports = (model.selectedData?.history ?? []) + (model.currentAnalysis.map { [$0] } ?? [])
        return AnalysisHistoryPresentation.sorted(reports.filter { $0.termID == model.selectedTermID }).first
    }

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AI 成绩分析").font(.title3.weight(.semibold))
                Spacer()
                Button { historyOpen = true } label: {
                    HStack { Text("历史记录"); Image(systemName: "chevron.right") }
                }
                .disabled(!state.canAccessPrivateData || gradeDetail.isPresenting)
            }
            VStack(alignment: .leading, spacing: 12) {
                if model.recoveringAnalysisJob || model.analyzing || model.analysisJob?.status.isActive == true {
                    HStack {
                        ProgressView()
                        VStack(alignment: .leading) {
                            Text("正在分析本学期成绩")
                            if let status = model.analysisStatusText {
                                Text(status).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if model.canCancelAnalysisJob {
                            Button("取消", role: .destructive) { model.cancelAnalysis() }
                        } else if model.recoveringAnalysisJob {
                            Button("重试连接") { model.resumeAnalysisJob() }
                        }
                    }
                } else if model.analysisJobNeedsManualAttention {
                    HStack {
                        Text("分析任务状态待确认")
                        Spacer()
                        Button("重新查询") { model.resumeAnalysisJob() }
                    }
                }
                if let report = latestReport {
                    Button { showReport(report, origin: report == model.currentAnalysis ? currentAnalysisOrigin : .history) } label: {
                        HStack {
                            Image(systemName: "sparkles")
                            VStack(alignment: .leading, spacing: 3) {
                                Text("最新分析报告").font(.body.weight(.medium))
                                Text(AnalysisReportPresentation.displayTime(report.createdAt))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else if !model.analyzing && !model.recoveringAnalysisJob && model.analysisJob?.status.isActive != true {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("暂无分析报告")
                            Text("通过右上角菜单发起分析。").font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "sparkles") }
                }
                if let error = model.actionError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                    if model.analysisJob?.status == .failed && !model.analyzing && !model.recoveringAnalysisJob {
                        Button("重试分析") { model.generateAnalysis { showReport($0, origin: currentAnalysisOrigin) } }
                            .disabled(model.refreshing || model.offline || model.selectedData?.grades.isEmpty != false)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            Text("仅在你点击生成后，将当前学期课程名称、成绩、学分和绩点发送给已配置的模型服务。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var analysisHistory: some View {
        AnalysisHistoryView(snapshot: model.snapshot, selectedTermID: model.selectedTermID,
                            edgeActive: state.selectedTab == .analysis && reportRoute == nil,
                            open: { showReport($0, origin: .history) },
                            deleting: model.deletingHistory,
                            authenticationRevision: state.authenticationRevision,
                            clear: { termID, expectedTermID, completion in
                                model.deleteHistory(termID: termID, expectedTermID: expectedTermID,
                                                    completion: completion)
                            })
    }

    private var gradesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            let grades = model.selectedData?.grades ?? []
            GradeSectionHeader(showsDelete: false, deleting: model.deleting,
                               deleteDisabled: true, onDelete: {})
            if grades.isEmpty {
                ContentUnavailableView("暂无课程成绩", systemImage: "doc.text",
                                       description: Text("导入并确认成绩后，这里会显示课程明细。"))
            } else if UIDevice.current.userInterfaceIdiom == .pad {
                let count = GradeCardLayout.columns(viewport: viewportSize,
                    contentWidth: max(0, viewportSize.width - 32), usesLargeText: dynamicTypeSize >= .xxxLarge)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: GradeCardLayout.spacing), count: count),
                          alignment: .leading, spacing: GradeCardLayout.spacing) {
                    ForEach(grades) { grade in
                        Button { openGradeDetail(grade) } label: { GradeCardContent(grade: grade) }
                            .buttonStyle(.plain)
                            .modifier(GradeZoomSource(grade: grade, namespace: gradeZoomNamespace))
                    }
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(grades) { grade in
                        Button { openGradeDetail(grade) } label: {
                            GradeRowContent(grade: grade, titleMinimumHeight: gradeTitleMinimumHeight,
                                            scoreColumnWidth: gradeScoreColumnWidth, minimumHeight: gradeRowMinimumHeight)
                        }
                            .buttonStyle(.plain)
                            .modifier(GradeZoomSource(grade: grade, namespace: gradeZoomNamespace))
                        if grade.id != grades.last?.id { Divider().padding(.leading, 14) }
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

}

@MainActor
private struct GradeAssociationInvalidation: ViewModifier {
    @ObservedObject var state: AppState
    @ObservedObject var model: AnalysisViewModel
    @ObservedObject var detail: GradeDetailCoordinator
    @ObservedObject var store: GradeAssociationStore

    func body(content: Content) -> some View {
        content
            .onChange(of: state.authenticationRevision) { _, _ in store.invalidate() }
            .onChange(of: state.canAccessPrivateData) { _, allowed in
                if !allowed { store.invalidate() }
            }
            .onChange(of: model.snapshot) { _, _ in reload() }
            .onChange(of: state.courseSnapshotVersion) { _, _ in reload() }
    }

    private func reload() {
        store.invalidate()
        if let route = detail.route { store.load(termID: route.context.termID) }
    }
}

struct GradeZoomSourceID: Hashable {
    let termID: Int
    let gradeID: Int

    init(grade: GradeRecord) {
        termID = grade.termID
        gradeID = grade.id
    }
}

private struct GradeZoomSource: ViewModifier {
    let grade: GradeRecord
    let namespace: Namespace.ID

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: GradeZoomSourceID(grade: grade), in: namespace)
        } else {
            content
        }
    }
}

struct GradeCardContent: View {
    let grade: GradeRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(grade.courseName).font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(grade.courseType ?? "课程性质未提供").font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(grade.score ?? "未公布")
                    .font(grade.score == nil ? .subheadline.weight(.semibold) : .title2.weight(.bold))
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                Text("学分 \(grade.credits.map { String($0) } ?? "—")")
                Text("绩点 \(grade.gradePoint.map { String($0) } ?? "—")")
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct GradeRowContent: View {
    let grade: GradeRecord
    let titleMinimumHeight: CGFloat
    let scoreColumnWidth: CGFloat
    let minimumHeight: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(grade.courseName)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: titleMinimumHeight, alignment: .topLeading)
                Text("\(grade.courseType ?? "课程性质未提供") · \(grade.credits.map { String($0) } ?? "—") 学分 · GPA \(grade.gradePoint.map { String($0) } ?? "—")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text("成绩")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(grade.score ?? "未公布")
                    .font(grade.score == nil
                          ? .subheadline.weight(.semibold)
                          : .title2.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(width: scoreColumnWidth, alignment: .trailing)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .frame(minHeight: minimumHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct GradeSectionHeader: View {
    let showsDelete: Bool
    let deleting: Bool
    let deleteDisabled: Bool
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            heading
            Spacer(minLength: 0)
            if showsDelete { deleteButton }
        }
    }

    private var heading: some View {
        Text("课程成绩").font(.title3.weight(.semibold))
    }

    private var deleteButton: some View {
        GradeDeleteButton(deleting: deleting, disabled: deleteDisabled, action: onDelete)
    }
}

struct GradeDeleteButton: View {
    let deleting: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Menu {
            Button(role: .destructive, action: action) {
                Label("删除本学期成绩", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(deleting ? "正在删除本学期成绩" : "课程成绩操作")
        .accessibilityHint("显示删除本学期成绩操作")
        .disabled(disabled)
    }
}
