import SwiftUI
import UIKit

private struct SettingsNavigatorKey: EnvironmentKey {
    static let defaultValue: SettingsNavigator? = nil
}

extension EnvironmentValues {
    var settingsNavigator: SettingsNavigator? {
        get { self[SettingsNavigatorKey.self] }
        set { self[SettingsNavigatorKey.self] = newValue }
    }
}

/// Routes Settings destinations through UIKit so a pushed host can participate in the
/// tab controller's native `hidesBottomBarWhenPushed` and interactive-pop lifecycle.
@MainActor
final class SettingsNavigator: ObservableObject {
    fileprivate weak var navigationController: SettingsNavigationController?
    weak var outerNavigationController: NativeRootNavigationController?

    /// Only the About page participates in this isolated iPhone experiment.
    func pushAbout<Content: View>(title: String, @ViewBuilder content: () -> Content) {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let outerNavigationController else {
            push(title: title, content: content)
            return
        }
        let host = UIHostingController(rootView: AnyView(content().environment(\.settingsNavigator, self)))
        host.title = title
        host.navigationItem.largeTitleDisplayMode = .never
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        NavigationTransitionDiagnostics.shared.start(navigation: outerNavigationController, destination: host)
        #endif
        outerNavigationController.pushExperimentalDestination(host)
    }

    func push<Content: View>(title: String, allowsProfileEditorSwipe: Bool = false,
                             @ViewBuilder content: () -> Content) {
        guard let navigationController else { return }
        let root = AnyView(content().environment(\.settingsNavigator, self))
        let host: UIHostingController<AnyView> = allowsProfileEditorSwipe
            ? ProfileEditorHostingController(rootView: root) : UIHostingController(rootView: root)
        host.title = title
        host.navigationItem.largeTitleDisplayMode = .never
        host.hidesBottomBarWhenPushed = true
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        if title == "关于航的助手", NavigationTransitionDiagnostics.shared.scenario == .c {
            NavigationTransitionDiagnostics.shared.start(navigation: navigationController, destination: host)
        }
        #endif
        navigationController.pushViewController(host, animated: true)
    }

    func pop() {
        navigationController?.popViewController(animated: true)
    }
}

/// The tab controller remains the root item; UIKit owns the push and pop.
@MainActor
final class NativeRootNavigationController: UINavigationController, UINavigationControllerDelegate {
    override init(rootViewController: UIViewController) {
        super.init(rootViewController: rootViewController)
        delegate = self
        setNavigationBarHidden(true, animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(rootViewController:)") }

    func pushExperimentalDestination(_ controller: UIViewController) {
        guard viewControllers.count == 1, transitionCoordinator == nil else { return }
        pushViewController(controller, animated: true)
    }

    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController, animated: Bool) {
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        NavigationTransitionDiagnostics.shared.event("willShow-before", navigation: navigationController, shown: viewController)
        #endif
        setNavigationBarHidden(viewController === viewControllers.first, animated: animated)
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        NavigationTransitionDiagnostics.shared.event("willShow-after", navigation: navigationController, shown: viewController)
        #endif
        transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
            #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
            if let self { NavigationTransitionDiagnostics.shared.completion("transition-completion-before", navigation: self, cancelled: context.isCancelled) }
            #endif
            self?.reconcileNavigationBar()
            #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
            if let self { NavigationTransitionDiagnostics.shared.completion("transition-completion-after", navigation: self, cancelled: context.isCancelled) }
            #endif
        }
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController, animated: Bool) {
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        NavigationTransitionDiagnostics.shared.event("didShow-before", navigation: navigationController, shown: viewController)
        #endif
        reconcileNavigationBar()
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        NavigationTransitionDiagnostics.shared.event("didShow", navigation: navigationController, shown: viewController)
        #endif
    }

    private func reconcileNavigationBar() {
        let shouldHide = topViewController === viewControllers.first
        guard isNavigationBarHidden != shouldHide else { return }
        setNavigationBarHidden(shouldHide, animated: false)
    }
}

private final class ProfileEditorHostingController: UIHostingController<AnyView> {}

@MainActor
final class SettingsNavigationController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    let navigator: SettingsNavigator
    var stackVisibilityDidChange: (() -> Void)?
    private weak var previousPopGestureDelegate: UIGestureRecognizerDelegate?
    private var ownsProfilePopGesture = false

    init(state: AppState) {
        let navigator = SettingsNavigator()
        let root = UIHostingController(
            rootView: AnyView(SettingsView(state: state).environment(\.settingsNavigator, navigator))
        )
        root.title = ""
        root.navigationItem.largeTitleDisplayMode = .never
        self.navigator = navigator
        super.init(rootViewController: root)
        navigator.navigationController = self
        delegate = self
        navigationBar.prefersLargeTitles = true
    }

    required init?(coder: NSCoder) {
        fatalError("Use init(state:)")
    }

    var isShowingSecondaryPage: Bool {
        viewControllers.count > 1
    }

    #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController, animated: Bool) {
        NavigationTransitionDiagnostics.shared.event("willShow", navigation: navigationController, shown: viewController)
        transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
            if let self { NavigationTransitionDiagnostics.shared.completion("transition-completion", navigation: self, cancelled: context.isCancelled) }
        }
    }
    #endif

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController,
                              animated: Bool) {
        #if DEBUG || NAV_TRANSITION_DIAGNOSTICS
        NavigationTransitionDiagnostics.shared.event("didShow", navigation: navigationController, shown: viewController)
        #endif
        if viewController is ProfileEditorHostingController {
            if !ownsProfilePopGesture {
                previousPopGestureDelegate = interactivePopGestureRecognizer?.delegate
                ownsProfilePopGesture = true
            }
            interactivePopGestureRecognizer?.delegate = self
            interactivePopGestureRecognizer?.isEnabled = true
        } else if ownsProfilePopGesture {
            interactivePopGestureRecognizer?.delegate = previousPopGestureDelegate
            previousPopGestureDelegate = nil
            ownsProfilePopGesture = false
        }
        stackVisibilityDidChange?()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        return topViewController is ProfileEditorHostingController && viewControllers.count > 1
            && transitionCoordinator == nil
    }
}

/// Keeps settings rows visually equivalent to `NavigationLink` while routing their
/// destination through the enclosing UIKit navigation controller.
struct SettingsNavigationButton<Label: View>: View {
    let action: () -> Void
    private let label: Label

    init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button {
            AppHaptics.trigger(.settingsNavigation)
            action()
        } label: {
            HStack(spacing: 12) {
                label
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
