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
    weak var outerContainer: SettingsNavigationContainer?
    let rootBar = SettingsPageNavigationBar(item: SettingsPageNavigationItem(title: ""))
    var usesCustomNavigation: Bool { UIDevice.current.userInterfaceIdiom == .phone && outerContainer != nil }

    func push<Content: View>(title: String, allowsProfileEditorSwipe: Bool = false,
                             @ViewBuilder content: () -> Content) {
        let root = AnyView(content().environment(\.settingsNavigator, self))
        if usesCustomNavigation, let outerContainer {
            let back = SettingsPageNavigationItem.Action(title: "返回", systemImage: "chevron.left") { [weak self] in self?.pop() }
            let page = SettingsNavigationPage(item: SettingsPageNavigationItem(title: title, leading: [back], backgroundColor: UIColor.systemGroupedBackground.withAlphaComponent(0.85))) { root }
            _ = outerContainer.push(page)
            return
        }
        guard let navigationController else { return }
        let host: UIHostingController<AnyView> = allowsProfileEditorSwipe
            ? ProfileEditorHostingController(rootView: root) : UIHostingController(rootView: root)
        host.title = title
        host.navigationItem.largeTitleDisplayMode = .never
        host.hidesBottomBarWhenPushed = true
        navigationController.pushViewController(host, animated: true)
    }

    func pop() {
        if usesCustomNavigation { _ = outerContainer?.pop() }
        else { navigationController?.popViewController(animated: true) }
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


    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController,
                              animated: Bool) {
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
