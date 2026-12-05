import SwiftUI

struct TimetableZoomSource: ViewModifier {
    let context: TimetableDetailContext
    let namespace: Namespace.ID

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: context, in: namespace)
        } else {
            content
        }
    }
}

struct ManualCourseZoomSource: ViewModifier {
    let cell: TimetableEmptyCellSelection
    let namespace: Namespace.ID
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.matchedTransitionSource(id: cell, in: namespace) }
        else { content }
    }
}

/// A complete horizontal page: its dates stay above its own vertical grid.
@MainActor
struct TimetableWeekPage<Header: View, Grid: View>: View {
    @ObservedObject var emptyCellSelection: TimetableEmptyCellSelectionCoordinator
    @ObservedObject var detail: TimetableCourseDetailCoordinator
    @ObservedObject var manualCourseEditor: ManualCourseEditorCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var zoomNamespace
    @State private var presentedRoute: TimetableDetailRoute?
    @State private var presentedRouteID: UUID?
    @State private var confirmingDelete = false
    @State private var presentedManualRoute: ManualCourseEditorPresentationRoute?
    @State private var presentedManualRouteID: UUID?
    let projection: WeeklyTimetableProjection
    let periodCount: Int
    let dynamicScale: CGFloat
    let bottomPadding: CGFloat
    let header: (WeeklyTimetableProjection, TimetableGridMetrics) -> Header
    let grid: (WeeklyTimetableProjection, TimetableGridMetrics, TimetableEmptyCellSelection?, Namespace.ID) -> Grid
    let showUnplaced: ([UnplacedCourse]) -> Void

    init(emptyCellSelection: TimetableEmptyCellSelectionCoordinator,
         detail: TimetableCourseDetailCoordinator, manualCourseEditor: ManualCourseEditorCoordinator,
         projection: WeeklyTimetableProjection,
         periodCount: Int, dynamicScale: CGFloat, bottomPadding: CGFloat,
         header: @escaping (WeeklyTimetableProjection, TimetableGridMetrics) -> Header,
         grid: @escaping (WeeklyTimetableProjection, TimetableGridMetrics, TimetableEmptyCellSelection?, Namespace.ID) -> Grid,
         showUnplaced: @escaping ([UnplacedCourse]) -> Void) {
        self.emptyCellSelection = emptyCellSelection
        self.detail = detail
        self.manualCourseEditor = manualCourseEditor
        self.projection = projection
        self.periodCount = periodCount
        self.dynamicScale = dynamicScale
        self.bottomPadding = bottomPadding
        self.header = header
        self.grid = grid
        self.showUnplaced = showUnplaced
    }

    var body: some View {
        VStack(spacing: 0) {
            if !projection.unplaced.isEmpty {
                Button { showUnplaced(projection.unplaced) } label: {
                    Label("\(projection.unplaced.count) 门课程未能定位节次，点按查看",
                          systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal).padding(.bottom, 8)
            }
            if projection.placements.isEmpty && projection.unplaced.isEmpty {
                Label("本周暂无课程", systemImage: "calendar.badge.checkmark")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            GeometryReader { geometry in
                let metrics = TimetableGridMetrics(viewportWidth: geometry.size.width,
                                                   rowCount: periodCount,
                                                   dynamicScale: dynamicScale)
                VStack(spacing: 0) {
                    header(projection, metrics)
                    ScrollView(.vertical) {
                        grid(projection, metrics, emptyCellSelection.selected ?? emptyCellSelection.animationSource, zoomNamespace)
                            .padding(.bottom, bottomPadding)
                    }
                }
                .frame(width: metrics.width)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .bottom)
        .onChange(of: detail.route?.id) { _, _ in
            guard let route = detail.route else { presentedRoute = nil; return }
            guard route.usesFullScreen, route.context.week == projection.week,
                  route.context.termID == projection.term.id, presentedRouteID == nil else { return }
            presentedRouteID = route.id
            presentedRoute = route
        }
        .fullScreenCover(item: $presentedRoute, onDismiss: finishPresentation) { route in
            if #available(iOS 18.0, *), !reduceMotion {
                fullScreenDetail(route)
                    .navigationTransition(.zoom(sourceID: route.context, in: zoomNamespace))
            } else {
                fullScreenDetail(route)
            }
        }
        .onChange(of: manualCourseEditor.route?.id) { _, _ in
            guard let route = manualCourseEditor.route else { presentedManualRoute = nil; return }
            guard let cell = route.sourceCell, cell.week == projection.week,
                  cell.termID == projection.term.id, presentedManualRouteID == nil else { return }
            presentedManualRouteID = route.id
            presentedManualRoute = route
        }
        .fullScreenCover(item: $presentedManualRoute, onDismiss: finishManualPresentation) { route in
            if let cell = route.sourceCell {
                if #available(iOS 18.0, *), !reduceMotion {
                    manualForm(route).navigationTransition(.zoom(sourceID: cell, in: zoomNamespace))
                } else { manualForm(route) }
            }
        }
    }

    private func finishManualPresentation() {
        if let id = presentedManualRouteID { manualCourseEditor.finishFullScreen(id: id) }
        presentedManualRouteID = nil
    }

    private func manualForm(_ route: ManualCourseEditorPresentationRoute) -> some View {
        ManualCourseEditorView(route: route, maximumFormHeight: 0, onClose: {
            guard manualCourseEditor.route?.id == route.id else { return }
            presentedManualRoute = nil
        }, onSaveSuccess: {
            manualCourseEditor.markFullScreenSaved(id: route.id)
            emptyCellSelection.invalidateAnimationSource()
        })
    }

    private func finishPresentation() {
        guard let id = presentedRouteID else { return }
        if detail.route?.id == id {
            if detail.phase != .closing { _ = detail.beginClose(id: id) }
            detail.finish(id: id)
        }
        confirmingDelete = false
        presentedRouteID = nil
    }

    private func fullScreenDetail(_ route: TimetableDetailRoute) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    courseOverview(route)
                    teachingInformation(route.course)
                    if route.editableManualCourse != nil {
                        HStack {
                            Button("编辑") { beginAction(.edit, route: route) }.buttonStyle(.bordered)
                            Button("删除", role: .destructive) { confirmingDelete = true }.buttonStyle(.bordered)
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .leading).frame(maxWidth: .infinity).padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("课程详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { if detail.route?.id == route.id { presentedRoute = nil } } label: {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                    }.accessibilityLabel("返回")
                }
            }
            .confirmationDialog("删除这门课程？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) { beginAction(.delete, route: route) }
                Button("取消", role: .cancel) { }
            }
        }
        .onAppear { detail.markOpen(id: route.id) }
    }

    private func courseOverview(_ route: TimetableDetailRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(route.courseColor)
                    .frame(width: 4, height: 25).accessibilityHidden(true)
                Text(route.course.name).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            }
            Text(TimetableFullScreenDetailDisplay.date(route.course.date))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(TimetableCourseDetailText.time(route.course))
                .font(.title2.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func teachingInformation(_ course: CourseSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("教学信息").font(.headline)
            teachingRow("教室", symbol: "mappin.and.ellipse") {
                Text(TimetableCourseDetailText.nonempty(course.room))
            }
            Divider()
            teachingRow("任课教师", symbol: "person.crop.circle") {
                let teachers = TimetableFullScreenDetailDisplay.teachers(course)
                ForEach(Array(teachers.enumerated()), id: \.offset) { _, teacher in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(teacher.name)
                        if let title = teacher.title { Text(title).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if course.teacherDetails?.isEmpty == false,
                   let raw = course.teacher?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !raw.isEmpty, !(teachers.count == 1 && teachers[0].name == raw && teachers[0].title == nil) {
                    Text("教师原文：\(raw)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let weeks = course.weekExpression, !weeks.isEmpty {
                Divider()
                teachingRow("教学周", symbol: "calendar") { Text(weeks) }
            }
            if let first = course.startPeriod, let last = course.endPeriod {
                Divider()
                teachingRow("节次", symbol: "number") { Text("第 \(first)–\(last) 节") }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func teachingRow<Content: View>(_ title: String, symbol: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) { content() }
                    .font(.body).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }

    private func beginAction(_ action: TimetableManualCourseAction, route: TimetableDetailRoute) {
        guard detail.beginAction(action, id: route.id) else { return }
        presentedRoute = nil
    }
}

enum TimetableFullScreenDetailDisplay {
    struct Teacher: Equatable {
        let name: String
        let title: String?
    }

    static func teachers(_ course: CourseSession) -> [Teacher] {
        guard let details = course.teacherDetails, !details.isEmpty else {
            return [Teacher(name: TimetableCourseDetailText.nonempty(course.teacher), title: nil)]
        }
        let teachers = details.compactMap { item -> Teacher? in
            let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = item.raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (name?.isEmpty == false ? name : nil) ?? raw
            guard !displayName.isEmpty else { return nil }
            let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Teacher(name: displayName, title: name?.isEmpty == false && title?.isEmpty == false ? title : nil)
        }
        return teachers.isEmpty ? [Teacher(name: TimetableCourseDetailText.nonempty(course.teacher), title: nil)] : teachers
    }

    static func date(_ value: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = timeZone
        parser.dateFormat = "yyyy-MM-dd"
        parser.isLenient = false
        guard let parsed = parser.date(from: value), parser.string(from: parsed) == value else { return value }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = calendar.component(.year, from: parsed) == calendar.component(.year, from: now)
            ? "M月d日 · EEEE" : "yyyy年M月d日 · EEEE"
        return formatter.string(from: parsed)
    }
}
