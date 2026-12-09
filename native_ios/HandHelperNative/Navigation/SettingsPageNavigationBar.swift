import SwiftUI
import UIKit

/// A navigation item belongs to its page, including the actions and accessibility text.
struct SettingsPageNavigationItem {
    struct Action {
        let title: String
        let systemImage: String
        let perform: () -> Void
        var enabled = true
        var prominent = false
        init(title: String, systemImage: String, enabled: Bool = true, prominent: Bool = false,
             perform: @escaping () -> Void) {
            self.title = title
            self.systemImage = systemImage
            self.enabled = enabled
            self.prominent = prominent
            self.perform = perform
        }
    }
    var title: String
    var leading: [Action] = []
    var trailing: [Action] = []
    var backgroundColor: UIColor = .clear
}

@MainActor
protocol SettingsPageNavigationBarProviding: AnyObject {
    var transitionNavigationBar: SettingsPageNavigationBar? { get }
}

/// Owns the content of one page's bar. Borrowing moves the live view, never a snapshot.
@MainActor
final class SettingsPageNavigationBar: UIView {
    let contentController: UIHostingController<SettingsPageBarContent>
    private(set) var isLoaned = false
    private var edgeInteraction: UIInteraction?
    private weak var associatedScrollView: UIScrollView?
    private var desiredBackgroundColor: UIColor

    init(item: SettingsPageNavigationItem) {
        contentController = UIHostingController(rootView: SettingsPageBarContent(item: item))
        desiredBackgroundColor = item.backgroundColor
        super.init(frame: .zero)
        backgroundColor = item.backgroundColor
        contentController.view.backgroundColor = .clear
        addSubview(contentController.view)
    }

    required init?(coder: NSCoder) { fatalError("Use init(item:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !isLoaned { contentController.view.frame = bounds }
    }

    func update(item: SettingsPageNavigationItem) {
        contentController.rootView = SettingsPageBarContent(item: item)
        desiredBackgroundColor = item.backgroundColor
        if !isLoaned { backgroundColor = item.backgroundColor }
    }

    /// The owner supplies its actual UIKit scroll view; SwiftUI internals are never searched.
    func associateScrollView(_ scrollView: UIScrollView?) {
        if associatedScrollView === scrollView { return }
        if let edgeInteraction { removeInteraction(edgeInteraction); self.edgeInteraction = nil }
        associatedScrollView = scrollView
        if #available(iOS 26.0, *), let scrollView {
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.scrollView = scrollView
            interaction.edge = .top
            scrollView.topEdgeEffect.style = .soft
            addInteraction(interaction)
            edgeInteraction = interaction
        }
    }

    func takeContent() -> UIView? {
        guard !isLoaned, contentController.view.superview === self else { return nil }
        isLoaned = true
        let content = contentController.view!
        content.removeFromSuperview()
        return content
    }

    func returnContent(_ content: UIView) {
        guard isLoaned, content === contentController.view else { return }
        content.removeFromSuperview()
        addSubview(content)
        content.frame = bounds
        isLoaned = false
        backgroundColor = desiredBackgroundColor
    }
}

struct SettingsPageBarContent: View {
    let item: SettingsPageNavigationItem
    var body: some View {
        ZStack {
            Text(item.title).font(.headline).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 90)
            HStack {
                HStack(spacing: 8) { actions(item.leading) }
                Spacer(minLength: 0)
                HStack(spacing: 8) { actions(item.trailing) }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    @ViewBuilder private func actions(_ actions: [SettingsPageNavigationItem.Action]) -> some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
            if #available(iOS 26.0, *) {
                if action.prominent {
                    Button(action: action.perform) { actionLabel(action) }
                        .buttonStyle(.glassProminent).buttonBorderShape(.circle)
                        .tint(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 166/255, green: 154/255, blue: 242/255, alpha: 1) : UIColor(red: 112/255, green: 101/255, blue: 196/255, alpha: 1) }))
                        .disabled(!action.enabled).accessibilityLabel(action.title)
                } else {
                    Button(action: action.perform) { actionLabel(action) }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                        .disabled(!action.enabled).accessibilityLabel(action.title)
                }
            } else {
                Button(action: action.perform) { actionLabel(action).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.plain).disabled(!action.enabled).accessibilityLabel(action.title)
            }
        }
    }

    @ViewBuilder private func actionLabel(_ action: SettingsPageNavigationItem.Action) -> some View {
        if action.systemImage.isEmpty { Text(action.title) } else { Image(systemName: action.systemImage) }
    }
}

/// A normal SwiftUI page hosted with an app-owned bar; modal content remains independent.
@MainActor
final class SettingsNavigationPage<Content: View>: UIViewController, SettingsPageNavigationBarProviding {
    let settingsPageNavigationBar: SettingsPageNavigationBar
    var transitionNavigationBar: SettingsPageNavigationBar? { settingsPageNavigationBar }
    private let content: UIHostingController<Content>

    init(item: SettingsPageNavigationItem, @ViewBuilder content: () -> Content) {
        settingsPageNavigationBar = SettingsPageNavigationBar(item: item)
        self.content = UIHostingController(rootView: content())
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(item:content:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        addChild(content)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(content.view)
        content.didMove(toParent: self)
        let barController = settingsPageNavigationBar.contentController
        addChild(barController)
        view.addSubview(settingsPageNavigationBar)
        barController.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = max(44, settingsPageNavigationBar.contentController.sizeThatFits(in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height)
        settingsPageNavigationBar.frame = CGRect(x: 0, y: view.safeAreaInsets.top, width: view.bounds.width, height: height)
        if content.additionalSafeAreaInsets.top != height { content.additionalSafeAreaInsets.top = height }
    }
}

/// Embeds the same bar owned by the settings navigator in the root SwiftUI page.
struct SettingsRootBarHost: UIViewControllerRepresentable {
    let bar: SettingsPageNavigationBar
    let item: SettingsPageNavigationItem

    func makeUIViewController(context: Context) -> SettingsRootBarController {
        SettingsRootBarController(bar: bar)
    }

    func updateUIViewController(_ controller: SettingsRootBarController, context: Context) {
        bar.update(item: item)
    }
}

@MainActor
final class SettingsRootBarController: UIViewController {
    private let bar: SettingsPageNavigationBar
    init(bar: SettingsPageNavigationBar) { self.bar = bar; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(bar:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(bar.contentController)
        view.addSubview(bar)
        bar.contentController.didMove(toParent: self)
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); bar.frame = view.bounds }
}
