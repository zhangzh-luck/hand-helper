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
    @State private var gradeCoverRouteID: UUID?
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
                    GradeZoomPrototypeView()
                    #endif
                    termPicker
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
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                UIDevice.current.userInterfaceIdiom == .pad ? proxy.size : .zero
            } action: { size in
                viewportSize = size
            }
            .navigationTitle("成绩分析")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新成绩")
                        .disabled(model.refreshing || !state.canAccessPrivateData)
                }
            }
            .task { loadWallpaper(); model.loadIfNeeded() }
            .onChange(of: state.selectedTab) { _, tab in
                if tab == .analysis {
                    model.visibilityDidChange(true)
                } else {
                    model.visibilityDidChange(false)
                    gradeDetail.clear()
                }
            }
            .onChange(of: state.authenticationRevision) { _, _ in
                gradeDetail.clear()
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
            .fullScreenCover(item: $presentedGrade, onDismiss: finishGradePresentation) { route in
                if #available(iOS 18.0, *), !reduceMotion {
                    gradeFullScreen(route)
                        .navigationTransition(.zoom(sourceID: GradeZoomSourceID(grade: route.grade),
                                                    in: gradeZoomNamespace))
                } else {
                    gradeFullScreen(route)
                }
            }
            .sheet(item: $reportRoute) { route in
                GradeAIReportView(analysis: route.analysis, origin: route.origin) {
                    reportRoute = nil
                    model.generateAnalysis(force: true) { showReport($0, origin: .freshGeneration) }
                }
            }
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
              gradeCoverRouteID == nil,
              reportRoute == nil, deleteTermID == nil,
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
            gradeCoverRouteID = route.id
            presentedGrade = route
            AppHaptics.trigger(.detailOpened)
        }
    }

    private func finishGradePresentation() {
        if let id = gradeCoverRouteID, gradeDetail.route?.id == id {
            gradeDetail.clear()
        }
        gradeCoverRouteID = nil
    }

    private func gradeFullScreen(_ route: GradeDetailRoute) -> some View {
        NavigationStack {
            ScrollView {
                GradeExpandedContent(grade: route.grade, snapshot: model.snapshot,
                                     phase: associations.phases[route.context.termID] ?? .idle,
                                     retry: { associations.load(termID: route.context.termID, force: true) })
                    .frame(maxWidth: 1060)
                    .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("成绩详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        guard gradeDetail.route?.id == route.id else { return }
                        AppHaptics.trigger(.detailClosed)
                        presentedGrade = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .modifier(GradeBackButtonSurface())
                    }
                    .accessibilityLabel("返回")
                }
            }
        }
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
        guard !gradeDetail.isPresenting, deleteTermID == nil,
              state.selectedTab == .analysis, state.canAccessPrivateData else { return }
        reportRoute = AnalysisReportRoute(analysis: analysis, origin: origin)
    }

    private func confirmGradeDeletion() {
        guard !gradeDetail.isPresenting, reportRoute == nil, !model.deleting,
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
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("当前学期").font(.subheadline).foregroundStyle(.secondary)
                    Text(model.selectedTerm?.displayName ?? "选择学期")
                        .font(.headline).foregroundStyle(.primary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16))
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
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.system(.title2, design: .rounded, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AI 成绩分析").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 0) {
                if model.recoveringAnalysisJob {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.clockwise.circle")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("分析任务等待恢复")
                                .font(.body.weight(.medium))
                            Text("网络恢复后可使用相同任务标识继续查询，不会重复创建分析。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("重试连接") { model.resumeAnalysisJob() }
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(minHeight: 54)
                } else if model.analyzing || model.analysisJob?.status.isActive == true {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.analysisStatusText ?? "正在分析")
                                .font(.body.weight(.medium))
                            Text("任务已保存在服务器，可离开此页面后稍后继续查看。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if model.canCancelAnalysisJob {
                            Button("取消", role: .destructive) { model.cancelAnalysis() }
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .frame(minHeight: 54)
                    .accessibilityElement(children: .combine)
                } else if model.analysisJobNeedsManualAttention {
                    HStack(spacing: 12) {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("分析任务状态待确认")
                                .font(.body.weight(.medium))
                            Text("可使用原任务标识重新查询；不会自动创建新的分析请求。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("重新查询") { model.resumeAnalysisJob() }
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(minHeight: 54)
                } else {
                    Button {
                        if let result = model.currentAnalysis {
                            showReport(result, origin: currentAnalysisOrigin)
                        } else {
                            model.generateAnalysis { showReport($0, origin: currentAnalysisOrigin) }
                        }
                    } label: {
                        HStack {
                            Label(model.currentAnalysis == nil ? "生成 AI 成绩分析" : "查看 AI 成绩分析",
                                  systemImage: "sparkles")
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(model.refreshing || model.offline ||
                              model.selectedData?.grades.isEmpty != false)
                }
                Divider()
                Button {
                    withAnimation(.smooth) { historyOpen.toggle() }
                } label: {
                    HStack {
                        Text("历史分析")
                        Spacer()
                        Text("\(model.selectedData?.history.count ?? 0) 条")
                            .foregroundStyle(.secondary)
                        Image(systemName: historyOpen ? "chevron.down" : "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
                if historyOpen {
                    ForEach(model.selectedData?.history ?? []) { result in
                        Divider()
                        Button {
                            showReport(result, origin: .history)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.model).font(.body.weight(.medium))
                                Text(result.createdAt.replacingOccurrences(of: "T", with: " "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                    if model.selectedData?.history.isEmpty != false {
                        Text("当前学期还没有历史分析。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16))
            Text("仅在你点击生成后，将当前学期课程名称、成绩、学分和绩点发送给已配置的模型服务。")
                .font(.footnote).foregroundStyle(.secondary)
            if let error = model.actionError { Text(error).font(.footnote).foregroundStyle(.red) }
        }
    }

    private var gradesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            let grades = model.selectedData?.grades ?? []
            GradeSectionHeader(showsDelete: !grades.isEmpty && !model.offline,
                               deleting: model.deleting,
                               deleteDisabled: model.deleting || model.refreshing || model.analyzing) {
                confirmGradeDeletion()
            }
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

private struct GradeBackButtonSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content.background(.regularMaterial, in: Circle())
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let showsDelete: Bool
    let deleting: Bool
    let deleteDisabled: Bool
    let onDelete: () -> Void

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    heading
                    if showsDelete { deleteButton }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    heading
                    Spacer(minLength: 0)
                    if showsDelete { deleteButton }
                }
            }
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    let deleting: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Group {
                if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
                    GradeDeleteVisualLabel(deleting: deleting)
                        .glassEffect(.regular.tint(Color(uiColor: .systemRed)).interactive(),
                                     in: Capsule())
                } else {
                    GradeDeleteVisualLabel(deleting: deleting)
                        .background(Color(uiColor: .systemRed), in: Capsule())
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(deleting ? "正在删除本学期成绩" : "删除本学期成绩")
        .disabled(disabled)
    }
}

struct GradeDeleteVisualLabel: View {
    @ScaledMetric(relativeTo: .footnote) private var iconSize: CGFloat = 15
    let deleting: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "trash")
                .font(.system(size: iconSize, weight: .semibold))
            Text(deleting ? "正在删除" : "删除本学期成绩")
                .font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
    }
}
