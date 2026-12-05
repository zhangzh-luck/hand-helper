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

/// A complete horizontal page: its dates stay above its own vertical grid.
@MainActor
struct TimetableWeekPage<Header: View, Grid: View>: View {
    @ObservedObject var emptyCellSelection: TimetableEmptyCellSelectionCoordinator
    @ObservedObject var detail: TimetableCourseDetailCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var zoomNamespace
    @State private var presentedRoute: TimetableDetailRoute?
    @State private var presentedRouteID: UUID?
    @State private var confirmingDelete = false
    let projection: WeeklyTimetableProjection
    let periodCount: Int
    let dynamicScale: CGFloat
    let bottomPadding: CGFloat
    let header: (WeeklyTimetableProjection, TimetableGridMetrics) -> Header
    let grid: (WeeklyTimetableProjection, TimetableGridMetrics, TimetableEmptyCellSelection?, Namespace.ID) -> Grid
    let showUnplaced: ([UnplacedCourse]) -> Void

    init(emptyCellSelection: TimetableEmptyCellSelectionCoordinator,
         detail: TimetableCourseDetailCoordinator, projection: WeeklyTimetableProjection,
         periodCount: Int, dynamicScale: CGFloat, bottomPadding: CGFloat,
         header: @escaping (WeeklyTimetableProjection, TimetableGridMetrics) -> Header,
         grid: @escaping (WeeklyTimetableProjection, TimetableGridMetrics, TimetableEmptyCellSelection?, Namespace.ID) -> Grid,
         showUnplaced: @escaping ([UnplacedCourse]) -> Void) {
        self.emptyCellSelection = emptyCellSelection
        self.detail = detail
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
                        grid(projection, metrics, emptyCellSelection.selected, zoomNamespace)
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
                    Text(route.course.name).font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 14) {
                        Text("课程信息").font(.headline)
                        ForEach(TimetableDetailInformation.rows(for: route.course)) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.label).font(.caption).foregroundStyle(.secondary)
                                Text(row.value).font(.body).fixedSize(horizontal: false, vertical: true)
                            }.accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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

    private func beginAction(_ action: TimetableManualCourseAction, route: TimetableDetailRoute) {
        guard detail.beginAction(action, id: route.id) else { return }
        presentedRoute = nil
    }
}
