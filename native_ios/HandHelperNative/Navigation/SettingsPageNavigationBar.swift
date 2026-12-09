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

/// A single owner for the live backdrop and its public color-gradient fallback.
@MainActor
final class SettingsNavigationBackground: UIView {
    static let topExtension: CGFloat = 20
    static let bottomExtension: CGFloat = 24
    static let maximumFade: CGFloat = 64
    private let gradient = CAGradientLayer()
    private let edgeEffect = EdgeEffectView(frame: .zero)
    private(set) var usingPrivateBlur = false
    /// Can be disabled globally if private Core Animation interfaces change.
    static var privateBlurEnabled = true
    var color: UIColor = .clear { didSet { updateColors(); setNeedsLayout() } }
    /// Nil retains the existing navigation-bar policy based on background alpha.
    var blurEnabled: Bool? { didSet { setNeedsLayout() } }
    var fadeLength: CGFloat = SettingsNavigationBackground.maximumFade { didSet { setNeedsLayout() } }
    var onBlurAvailabilityChanged: ((Bool) -> Void)?
    var active = true { didSet { if active != oldValue { setNeedsLayout() } } }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(gradient)
        addSubview(edgeEffect)
        edgeEffect.isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(self, selector: #selector(transparencyChanged), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        updateColors()
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    @objc private func transparencyChanged() { setNeedsLayout() }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        let fade = max(0, min(fadeLength, bounds.height))
        let start = max(0, 1 - fade / max(bounds.height, 1))
        gradient.locations = [0, NSNumber(value: Double(start)), 1]
        CATransaction.commit()
        let resolved = color.resolvedColor(with: traitCollection)
        let shouldBlur = active && window != nil && Self.privateBlurEnabled && !UIAccessibility.isReduceTransparencyEnabled && (blurEnabled ?? (resolved.cgColor.alpha > 0.001))
        edgeEffect.frame = bounds
        edgeEffect.update(content: resolved, blur: shouldBlur, blurRadius: 1, alpha: 1,
                          rect: bounds, edge: .top, edgeSize: fade, transition: .immediate)
        let useEdge = shouldBlur && edgeEffect.hasAvailableBlur
        if usingPrivateBlur != useEdge {
            usingPrivateBlur = useEdge
            onBlurAvailabilityChanged?(useEdge)
        }
        edgeEffect.isHidden = !useEdge
        gradient.isHidden = useEdge
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateColors()
    }
    private func updateColors() {
        let resolved = color.resolvedColor(with: traitCollection)
        gradient.colors = [resolved.cgColor, resolved.cgColor, resolved.withAlphaComponent(0).cgColor]
    }
}

/// Owns the content of one page's bar. Borrowing moves the live view, never a snapshot.
@MainActor
final class SettingsPageNavigationBar: UIView {
    let contentController: UIHostingController<SettingsPageBarContent>
    private let backdrop = SettingsNavigationBackground()
    private(set) var isLoaned = false
    private var edgeInteraction: UIInteraction?
    private weak var associatedScrollView: UIScrollView?
    private var desiredBackgroundColor: UIColor
    private var rootManaged = false
    var onRootBlurAvailabilityChanged: ((Bool) -> Void)?

    init(item: SettingsPageNavigationItem) {
        contentController = UIHostingController(rootView: SettingsPageBarContent(item: item))
        desiredBackgroundColor = item.backgroundColor
        super.init(frame: .zero)
        backgroundColor = .clear
        backdrop.onBlurAvailabilityChanged = { [weak self] available in
            if #available(iOS 26.0, *) { self?.associatedScrollView?.topEdgeEffect.isHidden = available }
            self?.onRootBlurAvailabilityChanged?(available)
        }
        backdrop.color = item.backgroundColor
        addSubview(backdrop)
        contentController.view.backgroundColor = .clear
        addSubview(contentController.view)
    }

    required init?(coder: NSCoder) { fatalError("Use init(item:)") }

    /// The bar is only the button row; the backdrop must begin above the window,
    /// including the status-bar safe area, and end below the row's bottom edge.
    func backgroundFrame(in coordinateView: UIView) -> CGRect {
        let windowTop = window.map { convert($0.bounds, from: $0).minY } ?? 0
        let top = min(0, windowTop) - SettingsNavigationBackground.topExtension
        let bottom = bounds.maxY + SettingsNavigationBackground.bottomExtension
        return convert(CGRect(x: bounds.minX, y: top, width: bounds.width,
                              height: max(0, bottom - top)), to: coordinateView)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = backgroundFrame(in: self)
        if !isLoaned { contentController.view.frame = bounds }
    }

    func update(item: SettingsPageNavigationItem) {
        contentController.rootView = SettingsPageBarContent(item: item)
        if !rootManaged {
            desiredBackgroundColor = item.backgroundColor
            if !isLoaned { backdrop.color = item.backgroundColor }
        }
    }

    /// Root settings uses the existing bar background, shared with navigation transitions.
    func updateRootBackdrop(progress: CGFloat, editing: Bool, offset: CGFloat, active: Bool) {
        rootManaged = true
        let amount = editing ? min(1, max(0, offset / 20)) : 1 - min(1, max(0, progress))
        backdrop.active = active
        desiredBackgroundColor = UIColor.systemGroupedBackground.withAlphaComponent(0.85 * amount)
        if !isLoaned { backdrop.color = desiredBackgroundColor }
        if #available(iOS 26.0, *) { associatedScrollView?.topEdgeEffect.isHidden = backdrop.usingPrivateBlur }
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
            scrollView.topEdgeEffect.isHidden = backdrop.usingPrivateBlur
            addInteraction(interaction)
            edgeInteraction = interaction
        }
    }

    func takeContent() -> UIView? {
        guard !isLoaned, contentController.view.superview === self else { return nil }
        isLoaned = true
        backdrop.isHidden = true
        return contentController.view
    }

    func returnContent(_ content: UIView) {
        guard isLoaned, content === contentController.view else { return }
        if content.superview !== self {
            content.removeFromSuperview()
            addSubview(content)
        }
        content.frame = bounds
        isLoaned = false
        backdrop.color = desiredBackgroundColor
        backdrop.isHidden = false
    }

    var transitionBackgroundColor: UIColor { desiredBackgroundColor }
}

struct SettingsPageBarContent: View {
    let item: SettingsPageNavigationItem
    private let buttonHeight: CGFloat = 44
    var body: some View {
        ZStack {
            Text(item.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 90)
            HStack {
                HStack(spacing: 12) { actions(item.leading) }
                Spacer(minLength: 0)
                HStack(spacing: 12) { actions(item.trailing) }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 60)
    }

    @ViewBuilder private func actions(_ actions: [SettingsPageNavigationItem.Action]) -> some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
            if #available(iOS 26.0, *) {
                if action.prominent {
                    Button(action: action.perform) { actionLabel(action) }
                        .buttonStyle(.glassProminent).buttonBorderShape(action.systemImage.isEmpty ? .capsule : .circle)
                        .controlSize(.regular).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .background { expandedHitTarget(action) }
                        .tint(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 166/255, green: 154/255, blue: 242/255, alpha: 1) : UIColor(red: 112/255, green: 101/255, blue: 196/255, alpha: 1) }))
                        .disabled(!action.enabled).accessibilityLabel(action.title)
                } else {
                    Button(action: action.perform) { actionLabel(action) }
                        .buttonStyle(.glass).buttonBorderShape(action.systemImage.isEmpty ? .capsule : .circle)
                        .controlSize(.regular).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .background { expandedHitTarget(action) }
                        .disabled(!action.enabled).accessibilityLabel(action.title)
                }
            } else {
                Button(action: action.perform) { actionLabel(action).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.plain).disabled(!action.enabled).accessibilityLabel(action.title)
            }
        }
    }

    private func expandedHitTarget(_ action: SettingsPageNavigationItem.Action) -> some View {
        Button(action: action.perform) {
            Color.clear.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!action.enabled).accessibilityHidden(true)
    }

    @ViewBuilder private func actionLabel(_ action: SettingsPageNavigationItem.Action) -> some View {
        if action.systemImage.isEmpty {
            Text(action.title)
        } else {
            Image(systemName: action.systemImage).font(.system(size: 19, weight: .semibold))
        }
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
        let height = max(60, settingsPageNavigationBar.contentController.sizeThatFits(in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height)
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
