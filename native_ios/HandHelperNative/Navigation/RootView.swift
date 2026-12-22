import SwiftUI
import UIKit
import WidgetKit

@MainActor
struct RootView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var timetableDetail = TimetableCourseDetailCoordinator()
    @StateObject private var gradeDetail = GradeDetailCoordinator()
    @StateObject private var deleteConfirmation = DestructiveConfirmationCoordinator()
    @StateObject private var avatarPreviewCoordinator = AvatarPreviewCoordinator()
    @StateObject private var scheduleEditor = ScheduleEditorCoordinator()
    @StateObject private var manualCourseEditor = ManualCourseEditorCoordinator()
    @State private var avatarPreview: TodayAvatarPreviewRoute?
    @State private var avatarPreviewVisible = false
    @State private var widgetProbeMessage: String?

    private var presentation: some View {
        ZStack {
            switch state.entry {
            case .login:
                LoginView(state: state)
            case .verifying:
                AuthenticationVerificationView()
            case .offline:
                AuthenticationStatusView(title: "暂时无法验证登录状态", message: "请检查网络连接后重试。", retry: {
                    Task { await state.retrySessionVerification() }
                })
            case .credentialRecovery:
                AuthenticationStatusView(title: "无法清除旧登录凭据",
                                         message: state.credentialRemovalError ?? "请重试清理设备钥匙串。",
                                         retry: { _ = state.retryCredentialRemoval() })
            case .main:
                NativeTabContainer(state: state, onAvatarPreview: showAvatarPreview,
                                   avatarPreviewCoordinator: avatarPreviewCoordinator,
                                   timetableDetail: timetableDetail, gradeDetail: gradeDetail,
                                   deleteConfirmation: deleteConfirmation,
                                   scheduleEditor: scheduleEditor,
                                   manualCourseEditor: manualCourseEditor)
                    .ignoresSafeArea()
                    .allowsHitTesting((avatarPreview == nil || avatarPreviewCoordinator.nativeRoute != nil) && !timetableDetail.isOverlayPresenting &&
                                      !deleteConfirmation.isPresenting &&
                                      !scheduleEditor.isOverlayPresenting && !manualCourseEditor.isOverlayPresenting)
                    .accessibilityHidden((avatarPreview != nil && avatarPreviewCoordinator.nativeRoute == nil) || timetableDetail.isOverlayPresenting ||
                                         deleteConfirmation.isPresenting ||
                                         scheduleEditor.isOverlayPresenting || manualCourseEditor.isOverlayPresenting)
            }
            if let avatarPreview, avatarPreviewCoordinator.nativeRoute == nil,
               state.entry == .main, state.selectedTab == .today,
               state.canAccessPrivateData,
               avatarPreview.revision == state.authenticationRevision {
                TodayAvatarLightboxView(image: avatarPreview.image,
                                        sourceFrameInGlobal: avatarPreview.sourceFrameInGlobal,
                                        isVisible: avatarPreviewVisible,
                                        reduceMotion: reduceMotion,
                                        onClose: closeAvatarPreview)
                    .zIndex(1)
                    .allowsHitTesting(!deleteConfirmation.isPresenting)
                    .accessibilityHidden(deleteConfirmation.isPresenting)
                    .onAppear {
                        withAnimation(avatarPreviewAnimation) {
                            avatarPreviewVisible = true
                        }
                    }
            }
            if state.entry == .main {
                TimetableCourseDetailOverlay(detail: timetableDetail,
                                             confirmation: deleteConfirmation,
                                             reduceMotion: reduceMotion)
                    .zIndex(2)
                    .allowsHitTesting(!deleteConfirmation.isPresenting)
                    .accessibilityHidden(deleteConfirmation.isPresenting)
                ScheduleEditorOverlay(coordinator: scheduleEditor, reduceMotion: reduceMotion)
                    .zIndex(4)
                    .allowsHitTesting(!deleteConfirmation.isPresenting)
                    .accessibilityHidden(deleteConfirmation.isPresenting)
                ManualCourseEditorOverlay(coordinator: manualCourseEditor, reduceMotion: reduceMotion)
                    .zIndex(5)
                    .allowsHitTesting(!deleteConfirmation.isPresenting)
                    .accessibilityHidden(deleteConfirmation.isPresenting)
            }
        }
        .alert(deleteConfirmation.request?.kind.title ?? "",
               isPresented: Binding(get: { deleteConfirmation.alertVisible },
                                    set: { deleteConfirmation.setAlertVisible($0) }),
               presenting: deleteConfirmation.request) { request in
            Button(request.kind.deleteTitle, role: .destructive) {
                deleteConfirmation.confirm(id: request.id)
            }
            Button("取消", role: .cancel) {
                deleteConfirmation.cancel(id: request.id)
            }
        } message: { request in
            Text(request.kind.message)
        }
    }

    private var presentationLifecycle: some View {
        presentation
        .onChange(of: state.authenticationRevision) { _, _ in
            syncLiveActivities(reason: "authentication_revision")
            clearAvatarPreview()
            timetableDetail.clear()
            gradeDetail.clear()
            scheduleEditor.clear()
            manualCourseEditor.clear()
            deleteConfirmation.clear()
        }
        .onChange(of: state.currentProfile.avatarData) { _, _ in
            // The route owns a snapshot UIImage. Close it instead of allowing an
            // already-open preview to present an avatar that has since changed.
            clearAvatarPreview()
        }
        .onChange(of: avatarPreviewCoordinator.nativeRoute?.id) { oldID, newID in
            if newID == nil, let oldID, avatarPreview?.id == oldID { clearAvatarPreview() }
        }
        .onChange(of: state.selectedTab) { _, tab in
            if tab != .today { clearAvatarPreview() }
            if tab != .today { scheduleEditor.clear() }
            if tab != .timetable { timetableDetail.clear() }
            if tab != .timetable { manualCourseEditor.clear() }
            deleteConfirmation.clear()
        }
        .onChange(of: state.entry) { _, entry in
            syncLiveActivities(reason: "entry_changed")
            if entry != .main {
                clearAvatarPreview()
                timetableDetail.clear()
                gradeDetail.clear()
                scheduleEditor.clear()
                manualCourseEditor.clear()
                deleteConfirmation.clear()
            }
        }
        .onChange(of: timetableDetail.isPresenting) { _, presenting in
            if presenting {
                clearAvatarPreview()
                scheduleEditor.clear()
                manualCourseEditor.clear()
            }
        }
        .onChange(of: gradeDetail.isPresenting) { _, presenting in
            if presenting {
                clearAvatarPreview()
                timetableDetail.clear()
                scheduleEditor.clear()
                manualCourseEditor.clear()
            }
        }
        .onChange(of: scheduleEditor.isPresenting) { _, presenting in
            if presenting {
                clearAvatarPreview()
                timetableDetail.clear()
                gradeDetail.clear()
                manualCourseEditor.clear()
                deleteConfirmation.clear()
            }
        }
        .onChange(of: manualCourseEditor.isPresenting) { _, presenting in
            if presenting {
                clearAvatarPreview()
                timetableDetail.clear()
                gradeDetail.clear()
                scheduleEditor.clear()
                deleteConfirmation.clear()
            }
        }
    }

    var body: some View {
        presentationLifecycle
        .onChange(of: scenePhase) { _, phase in
            syncLiveActivities(reason: "scene_\(phase)")
            if phase != .active {
                timetableDetail.clear()
            }
        }
        .onChange(of: state.liveActivitiesEnabled) { _, _ in syncLiveActivities(reason: "app_switch") }
        .onChange(of: state.courseSnapshotVersion) { _, _ in syncLiveActivities(reason: "course_snapshot") }
        .onChange(of: state.localManualCourseChange) { _, _ in syncLiveActivities(reason: "manual_course") }
        .onChange(of: state.localScheduleVersion) { _, _ in syncLiveActivities(reason: "local_schedule") }
        .onOpenURL { url in
            if url.scheme == "handhelper", url.host == "widget-test" {
                let result = WidgetProbeStore.write(to: WidgetProbeStore.container())
                switch result {
                case .success:
                    widgetProbeMessage = "测试数据已写入，已请求刷新小组件。请返回桌面查看。"
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetProbeStore.kind)
                case .containerUnavailable:
                    widgetProbeMessage = "共享容器不可用，请检查 App Group 签名权限。"
                default:
                    widgetProbeMessage = "测试数据写入失败，请检查共享容器权限。"
                }
                return
            }
            guard url.scheme == "handhelper", url.host == "today",
                  state.entry == .main, state.canAccessPrivateData else { return }
            state.selectedTab = .today
        }
        .alert("今日课程共享测试", isPresented: Binding(
            get: { widgetProbeMessage != nil },
            set: { if !$0 { widgetProbeMessage = nil } }
        )) {
            Button("确定", role: .cancel) { widgetProbeMessage = nil }
        } message: { Text(widgetProbeMessage ?? "") }
        .task { syncLiveActivities(reason: "root_task") }
    }

    private func syncLiveActivities(reason: String) {
        state.liveActivityCoordinator.synchronize(state: state, foreground: scenePhase == .active,
                                                  reason: reason)
    }

    private func showAvatarPreview(_ route: TodayAvatarPreviewRoute) {
        guard state.entry == .main, state.selectedTab == .today,
              state.canAccessPrivateData,
              route.revision == state.authenticationRevision,
              avatarPreview == nil, !timetableDetail.isPresenting,
              !gradeDetail.isPresenting, !deleteConfirmation.isPresenting,
              !scheduleEditor.isPresenting, !manualCourseEditor.isPresenting else { return }
        avatarPreviewVisible = false
        avatarPreview = route
        avatarPreviewCoordinator.beginNative(route: route)
    }

    private func closeAvatarPreview() {
        guard let preview = avatarPreview, avatarPreviewVisible else { return }
        withAnimation(avatarPreviewAnimation, completionCriteria: .logicallyComplete) {
            avatarPreviewVisible = false
        } completion: {
            guard avatarPreview?.id == preview.id, !avatarPreviewVisible else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                avatarPreview = nil
                avatarPreviewCoordinator.finish(routeID: preview.id)
            }
        }
    }

    private var avatarPreviewAnimation: Animation {
        reduceMotion ? .linear(duration: 0.15) : .easeOut(duration: 0.28)
    }

    private func clearAvatarPreview() {
        let needsClear = AvatarPreviewClearPolicy.needsClear(isVisible: avatarPreviewVisible,
                                                             hasPreview: avatarPreview != nil)
        guard needsClear || avatarPreviewCoordinator.isSourceAvatarHidden else { return }
        if avatarPreviewVisible { avatarPreviewVisible = false }
        if avatarPreview != nil { avatarPreview = nil }
        avatarPreviewCoordinator.clear()
    }
}

enum AvatarPreviewClearPolicy {
    static func needsClear(isVisible: Bool, hasPreview: Bool) -> Bool { isVisible || hasPreview }
}

final class AvatarPreviewCoordinator: ObservableObject {
    @Published private(set) var isSourceAvatarHidden = false
    @Published private(set) var nativeRoute: TodayAvatarPreviewRoute?
    private var activeRouteID: UUID?

    func begin(routeID: UUID) {
        activeRouteID = routeID
        nativeRoute = nil
        isSourceAvatarHidden = true
    }

    func beginNative(route: TodayAvatarPreviewRoute) {
        guard activeRouteID == nil else { return }
        activeRouteID = route.id
        isSourceAvatarHidden = false
        nativeRoute = route
    }

    func finish(routeID: UUID) {
        guard activeRouteID == routeID else { return }
        activeRouteID = nil
        isSourceAvatarHidden = false
        nativeRoute = nil
    }

    func clear() {
        guard activeRouteID != nil || isSourceAvatarHidden || nativeRoute != nil else { return }
        activeRouteID = nil
        isSourceAvatarHidden = false
        nativeRoute = nil
    }
}

private struct AuthenticationVerificationView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityHidden(true)
            Text("航的助手")
                .font(.title3.weight(.semibold))
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("正在验证登录状态")
            Text("正在准备你的校园空间…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

private struct AuthenticationStatusView: View {
    let title: String
    let message: String
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            if retry == nil { ProgressView() }
            Text(title).font(.title3.bold())
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let retry { Button("重试", action: retry).buttonStyle(.borderedProminent) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

private struct NativeTabContainer: UIViewControllerRepresentable {
    @ObservedObject var state: AppState
    let onAvatarPreview: @MainActor (TodayAvatarPreviewRoute) -> Void
    let avatarPreviewCoordinator: AvatarPreviewCoordinator
    let timetableDetail: TimetableCourseDetailCoordinator
    let gradeDetail: GradeDetailCoordinator
    let deleteConfirmation: DestructiveConfirmationCoordinator
    let scheduleEditor: ScheduleEditorCoordinator
    let manualCourseEditor: ManualCourseEditorCoordinator

    func makeUIViewController(context: Context) -> SettingsNavigationContainer {
        let controller = NativeTabController(state: state, onAvatarPreview: onAvatarPreview,
                                             avatarPreviewCoordinator: avatarPreviewCoordinator,
                                             timetableDetail: timetableDetail, gradeDetail: gradeDetail,
                                             deleteConfirmation: deleteConfirmation,
                                             scheduleEditor: scheduleEditor,
                                             manualCourseEditor: manualCourseEditor)
        controller.selectedTabDidChange = { [weak state] tab in
            guard let state else { return }
            state.selectedTab = tab
        }
        let navigation = SettingsNavigationContainer(rootController: controller)
        controller.configureOuterSettingsNavigation(navigation)
        navigation.synchronizeAuthentication(revision: state.authenticationRevision)
        return navigation
    }

    func updateUIViewController(_ controller: SettingsNavigationContainer, context: Context) {
        controller.synchronizeAuthentication(revision: state.authenticationRevision)
        guard let tabController = controller.rootController as? NativeTabController else { return }
        tabController.apply(state: state,
                         suppressKeyboardTabBarUpdates: manualCourseEditor.isPresenting)
    }
}

final class NativeTabController: UITabBarController, UITabBarControllerDelegate, SettingsPageNavigationBarProviding {
    private var tabTransition: TelegramTabTransition?
    private weak var appState: AppState?
    private var keyboardCoversBottom = false
    // A centered course editor owns keyboard avoidance inside its own card. Letting
    // its keyboard alter the underlying tab controller's safe area would relayout
    // the timetable and its wallpaper behind the modal.
    private var suppressKeyboardTabBarUpdates = false
    private var detailPresented = false
    private var navigationDestinationPresented = false
    private var settingsProfileEditing = false
    private var settingsEditOwnsVisibility = false
    private var configuredHomeAvatarData: Data?
    private var hasConfiguredHomeAvatar = false

    var transitionNavigationBar: SettingsPageNavigationBar? {
        guard selectedIndex == AppTab.settings.rawValue,
              UIDevice.current.userInterfaceIdiom == .phone else { return nil }
        return (viewControllers?[AppTab.settings.rawValue] as? SettingsNavigationController)?.navigator.rootBar
    }

    func configureOuterSettingsNavigation(_ navigation: SettingsNavigationContainer) {
        guard let navigator = (viewControllers?[AppTab.settings.rawValue] as? SettingsNavigationController)?.navigator else { return }
        navigator.outerContainer = navigation
        navigator.objectWillChange.send()
    }

    init(state: AppState, onAvatarPreview: @escaping @MainActor (TodayAvatarPreviewRoute) -> Void = { _ in },
         avatarPreviewCoordinator: AvatarPreviewCoordinator = AvatarPreviewCoordinator(),
         timetableDetail: TimetableCourseDetailCoordinator? = nil,
         gradeDetail: GradeDetailCoordinator? = nil,
         deleteConfirmation: DestructiveConfirmationCoordinator? = nil,
         scheduleEditor: ScheduleEditorCoordinator? = nil,
         manualCourseEditor: ManualCourseEditorCoordinator? = nil,
         deviceIdiom: UIUserInterfaceIdiom = UIDevice.current.userInterfaceIdiom) {
        super.init(nibName: nil, bundle: nil)
        appState = state
        let useSidebar = Self.supportsIPadSidebar(deviceIdiom: deviceIdiom)
        viewControllers = AppTab.allCases.map { tab in
            let controller: UIViewController
            switch tab {
            case .today:
                controller = UIHostingController(rootView: TodayView(state: state, onAvatarPreview: onAvatarPreview,
                    avatarPreviewCoordinator: avatarPreviewCoordinator,
                    scheduleEditor: scheduleEditor ?? ScheduleEditorCoordinator(),
                    deleteConfirmation: deleteConfirmation ?? DestructiveConfirmationCoordinator()))
            case .settings:
                let navigation = SettingsNavigationController(state: state)
                navigation.stackVisibilityDidChange = { [weak self] in self?.updateTabVisibility() }
                controller = navigation
            case .analysis:
                controller = UIHostingController(rootView: AnalysisView(state: state,
                    gradeDetail: gradeDetail ?? GradeDetailCoordinator(),
                    timetableDetail: timetableDetail ?? TimetableCourseDetailCoordinator(),
                    deleteConfirmation: deleteConfirmation ?? DestructiveConfirmationCoordinator()))
            case .timetable:
                controller = UIHostingController(rootView: TimetableView(state: state,
                    detail: timetableDetail ?? TimetableCourseDetailCoordinator(),
                    manualCourseEditor: manualCourseEditor ?? ManualCourseEditorCoordinator(),
                    deleteConfirmation: deleteConfirmation ?? DestructiveConfirmationCoordinator()))
            }
            controller.tabBarItem = UITabBarItem(
                title: tab.tabBarTitle,
                image: UIImage(named: "\(tab.tabBarIconName)_normal")?.withRenderingMode(.alwaysTemplate),
                selectedImage: UIImage(named: "\(tab.tabBarIconName)_selected")?.withRenderingMode(.alwaysTemplate))
            controller.tabBarItem.tag = tab.rawValue
            controller.tabBarItem.accessibilityLabel = tab.tabBarTitle
            return controller
        }
        if #available(iOS 18.0, *), useSidebar {
            mode = .tabSidebar
        }
        delegate = self
        selectedIndex = state.selectedTab.rawValue
        configureAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(state:)") }

    static func supportsIPadSidebar(deviceIdiom: UIUserInterfaceIdiom) -> Bool {
        guard deviceIdiom == .pad else { return false }
        if #available(iOS 18.0, *) { return true }
        return false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let appState else { return }
        for (tab, controller) in zip(AppTab.allCases, viewControllers ?? []) {
            switch tab {
            case .today: appState.updateWallpaperContainerSize(controller.view.bounds.size, for: .today)
            case .timetable: appState.updateWallpaperContainerSize(controller.view.bounds.size, for: .timetable)
            case .analysis: appState.updateWallpaperContainerSize(controller.view.bounds.size, for: .analysis)
            case .settings: continue
            }
        }
#if DEBUG
        CourseEditorKeyboardLayoutDiagnostics.recordNativeContainer(
            bounds: view.bounds,
            safeAreaInsets: view.safeAreaInsets,
            timetableHost: viewControllers?[AppTab.timetable.rawValue].view,
            editorIsPresenting: suppressKeyboardTabBarUpdates)
#endif
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func configureAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        tabBar.tintColor = UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 166 / 255, green: 154 / 255, blue: 242 / 255, alpha: 1)
            }
            return UIColor(red: 112 / 255, green: 101 / 255, blue: 196 / 255, alpha: 1)
        }
    }

    func apply(state: AppState, suppressKeyboardTabBarUpdates: Bool = false) {
        let shouldSuppressKeyboardUpdates = Self.shouldSuppressKeyboardTabBarUpdates(
            forManualCourseEditor: suppressKeyboardTabBarUpdates)
        if self.suppressKeyboardTabBarUpdates != shouldSuppressKeyboardUpdates {
            self.suppressKeyboardTabBarUpdates = shouldSuppressKeyboardUpdates
            if shouldSuppressKeyboardUpdates {
                keyboardCoversBottom = false
            }
            updateTabVisibility()
        }
        let style: UIUserInterfaceStyle
        switch state.appearance {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
        }
        if overrideUserInterfaceStyle != style {
            overrideUserInterfaceStyle = style
        }
        if selectedIndex != state.selectedTab.rawValue {
            tabTransition?.finishBeforeNextSelection()
            selectedIndex = state.selectedTab.rawValue
            updateTabVisibility()
        }
        if detailPresented != state.isDetailPresented {
            detailPresented = state.isDetailPresented
            updateTabVisibility()
        }
        if navigationDestinationPresented != state.shouldHideTabBarForNavigation {
            navigationDestinationPresented = state.shouldHideTabBarForNavigation
            updateTabVisibility()
        }
        if settingsProfileEditing != state.isSettingsProfileEditing {
            settingsProfileEditing = state.isSettingsProfileEditing
            updateTabVisibility()
        }
        applyHomeTabImageIfNeeded(state: state)
    }

    static func shouldSuppressKeyboardTabBarUpdates(forManualCourseEditor isPresenting: Bool) -> Bool {
        isPresenting
    }

    @discardableResult
    private func applyHomeTabImageIfNeeded(state: AppState) -> Bool {
        let avatarData = state.currentProfile.avatarData
        guard !hasConfiguredHomeAvatar || configuredHomeAvatarData != avatarData else { return false }
        configuredHomeAvatarData = avatarData
        hasConfiguredHomeAvatar = true
        let images = Self.homeTabImages(avatar: state.homeAvatar)
        viewControllers?.first?.tabBarItem.image = images.normal
        viewControllers?.first?.tabBarItem.selectedImage = images.selected
        return true
    }

    static func homeTabImages(avatar: UIImage?) -> (normal: UIImage?, selected: UIImage?) {
        if let avatar {
            let image = avatar.withRenderingMode(.alwaysOriginal)
            return (image, image)
        }
        return (UIImage(named: "Life_normal")?.withRenderingMode(.alwaysTemplate),
                UIImage(named: "Life_selected")?.withRenderingMode(.alwaysTemplate))
    }

    func tabBarController(_ tabBarController: UITabBarController,
                          shouldSelect viewController: UIViewController) -> Bool {
        if viewController !== selectedViewController {
            tabTransition?.finishBeforeNextSelection()
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController,
                          animationControllerForTransitionFrom fromVC: UIViewController,
                          to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        guard tabBarController === self, fromVC !== toVC else { return nil }
        tabTransition?.finishBeforeNextSelection()
        tabTransition = nil
        guard viewIfLoaded?.window != nil, !detailPresented, !navigationDestinationPresented,
              !settingsProfileEditing,
              TelegramTabTransition.canAnimate(from: fromVC, to: toVC, roots: viewControllers ?? [],
                                                width: traitCollection.horizontalSizeClass,
                                                reduceMotion: UIAccessibility.isReduceMotionEnabled) else { return nil }
        let animator = TelegramTabTransition(tabs: self)
        animator.onCancellation = { [weak self, weak animator] destination in
            guard let self, self.tabTransition === animator,
                  let roots = self.viewControllers,
                  let target = roots.firstIndex(where: { $0 === destination }),
                  self.appState?.selectedTab.rawValue == target,
                  self.selectedIndex != target, let actual = AppTab(rawValue: self.selectedIndex) else { return }
            self.selectedTabDidChange?(actual)
        }
        tabTransition = animator
        return animator
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        let tab = AppTab(rawValue: selectedIndex) ?? .today
        guard appState?.selectedTab != tab else { return }
        // Main-tab switches intentionally have no custom haptic; other in-app
        // interactions remain mapped through AppHaptics.
        selectedTabDidChange?(tab)
    }

    var selectedTabDidChange: ((AppTab) -> Void)?

    private func updateTabVisibility() {
        // A UIKit-pushed Settings controller owns the bar's transition through
        // `hidesBottomBarWhenPushed`. Manual visibility changes would interrupt an
        // interactive pop (including a cancelled edge swipe), so leave it to UIKit.
        if selectedSettingsNavigationController?.isShowingSecondaryPage == true { return }
        let editing = selectedIndex == AppTab.settings.rawValue && settingsProfileEditing
        let shouldHide = editing || detailPresented || navigationDestinationPresented || keyboardCoversBottom
        if editing || settingsEditOwnsVisibility {
            if #available(iOS 18.0, *) {
                if isTabBarHidden != shouldHide { setTabBarHidden(shouldHide, animated: true) }
            } else {
                tabBar.isHidden = shouldHide
            }
            // Keep ownership while another active reason still hides the bar;
            // otherwise a keyboard dismissal could update only tabBar.isHidden
            // and leave the controller's iOS 18 visibility state stale.
            settingsEditOwnsVisibility = shouldHide
            return
        }
        guard tabBar.isHidden != shouldHide else { return }
        // UIKit owns the child safe-area inset. Change that ownership atomically so a
        // SwiftUI push/pop cannot briefly render one frame with the old inset.
        UIView.performWithoutAnimation {
            tabBar.isHidden = shouldHide
            view.setNeedsLayout()
            view.layoutIfNeeded()
        }
    }

    private var selectedSettingsNavigationController: SettingsNavigationController? {
        guard selectedIndex == AppTab.settings.rawValue else { return nil }
        return viewControllers?[AppTab.settings.rawValue] as? SettingsNavigationController
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        guard !suppressKeyboardTabBarUpdates else { return }
        guard let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = view.window else { return }
        let frame = view.convert(window.convert(endFrame, from: window.screen.coordinateSpace), from: window)
        let overlap = view.bounds.intersection(frame)
        keyboardCoversBottom = !overlap.isNull && overlap.width > view.bounds.width / 2 && overlap.maxY >= view.bounds.maxY - 1 && overlap.height > 0
        updateTabVisibility()
    }
}

#if DEBUG
@MainActor
enum CourseEditorKeyboardLayoutDiagnostics {
    private static let launchArgument = "-CourseEditorKeyboardLayoutDiagnostics"
    private static var lastNativeSignature: String?
    private static var lastTimetableSignature: String?

    static func recordNativeContainer(bounds: CGRect, safeAreaInsets: UIEdgeInsets,
                                      timetableHost: UIView?, editorIsPresenting: Bool) {
        guard editorIsPresenting, isEnabled else { return }
        let hostBounds = timetableHost?.bounds ?? .zero
        let hostInsets = timetableHost?.safeAreaInsets ?? .zero
        let signature = "native=\(bounds) safe=\(safeAreaInsets) host=\(hostBounds) hostSafe=\(hostInsets)"
        guard signature != lastNativeSignature else { return }
        lastNativeSignature = signature
        print("[CourseEditorKeyboardLayout] \(signature)")
    }

    static func recordTimetableViewport(size: CGSize, bottomSafeArea: CGFloat,
                                        editorIsPresenting: Bool) {
        guard editorIsPresenting, isEnabled else { return }
        let signature = "viewport=\(size) bottomSafe=\(bottomSafeArea)"
        guard signature != lastTimetableSignature else { return }
        lastTimetableSignature = signature
        print("[CourseEditorKeyboardLayout] \(signature)")
    }

    private static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }
}
#endif
