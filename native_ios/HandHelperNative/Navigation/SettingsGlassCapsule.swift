// Adapted from Telegram-iOS GlassBackgroundComponent.swift
// (GlassBackgroundView and GlassContextExtractableContainer), and
// NavigationBarComponent.swift / NavigationButtonComponent.swift.
// Revision: 4334a025cfdfcbf10ed5d98d5f07914797e7c19f; GPL-2.0-or-later.
// 2026-12-10: isolated UIKit rendering and layout; Telegram's context-menu,
// multi-capsule merging, and animation framework are intentionally not included.
import UIKit

/// A stable, independently owned glass surface and an independently owned
/// content container. No view-controller ownership changes when glass is lent.
@MainActor
final class SettingsGlassCapsule: UIControl {
    static let height: CGFloat = 44
    static let horizontalInset: CGFloat = 12
    static let textSize: CGFloat = 17

    enum Content: Equatable {
        case symbol(String)
        case text(String)
    }

    let contentView = UIView()
    private let effectView = UIVisualEffectView()
    private let fallbackView = UIView()
    private let label = UILabel()
    private let imageView = UIImageView()
    private weak var borrowedHost: UIView?
    private(set) var content: Content = .symbol("chevron.left")
    private(set) var glassTint: UIColor?
    private var action: (() -> Void)?
    private var cachedInteractive = true
    private var glassVisibilityAnimator: UIViewPropertyAnimator?
    var transitionView: UIView { effectView }
    var isGlassLent: Bool { borrowedHost != nil }

    func updateAnimatedTint(_ tint: UIColor?) {
        glassTint = tint
        updateEffect()
    }

    /// UIKit owns materialization of the live visual effect. The curve and
    /// duration follow Telegram's in-place materialize transition.
    func setTransitionVisible(_ visible: Bool, animated: Bool) {
        glassVisibilityAnimator?.stopAnimation(true)
        glassVisibilityAnimator = nil
        let effect: UIVisualEffect?
        if visible {
            if #available(iOS 26.0, *) {
                let glass = UIGlassEffect(style: .regular)
                glass.tintColor = glassTint
                glass.isInteractive = cachedInteractive
                effect = glass
            } else {
                effect = UIBlurEffect(style: .systemThinMaterial)
            }
        } else if #available(iOS 26.1, *) {
            effect = nil
        } else {
            effect = UIVisualEffect()
        }
        guard animated && !UIAccessibility.isReduceMotionEnabled else { effectView.effect = effect; return }
        let curve = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.3, y: 0.6),
                                            controlPoint2: CGPoint(x: 0.1, y: 1))
        let animator = UIViewPropertyAnimator(duration: 0.416 * 1.469, timingParameters: curve)
        glassVisibilityAnimator = animator
        animator.addAnimations { [weak self] in self?.effectView.effect = effect }
        animator.addCompletion { [weak self] _ in self?.glassVisibilityAnimator = nil }
        animator.startAnimation()
    }

    func clearContentEffects() {
        contentView.alpha = 1
        contentView.transform = .identity
        if #available(iOS 26.0, *) { _ = TGESetContentBlur(contentView.layer, 0) }
    }

    func finishGlassTransition() {
        glassVisibilityAnimator?.stopAnimation(true)
        glassVisibilityAnimator = nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        clipsToBounds = false
        isExclusiveTouch = true
        effectView.isUserInteractionEnabled = false
        fallbackView.isUserInteractionEnabled = false
        contentView.isUserInteractionEnabled = false
        addSubview(fallbackView)
        addSubview(effectView)
        addSubview(contentView)
        contentView.addSubview(label)
        contentView.addSubview(imageView)
        label.textAlignment = .center
        label.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: Self.textSize))
        label.adjustsFontForContentSizeCategory = true
        imageView.contentMode = .center
        addTarget(self, action: #selector(activate), for: .touchUpInside)
        NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        updateEffect()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// Updates existing views in place; callers can retain the capsule across states.
    func update(content: Content, accessibilityLabel: String, tint: UIColor?,
                enabled: Bool = true, interactive: Bool = true, action: @escaping () -> Void) {
        self.content = content
        self.action = action
        self.glassTint = tint
        cachedInteractive = interactive
        isEnabled = enabled
        accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        self.accessibilityLabel = accessibilityLabel
        switch content {
        case let .symbol(name):
            label.text = nil
            imageView.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold))
        case let .text(value):
            label.text = value
            imageView.image = nil
        }
        updateEffect()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Refresh callbacks and enabled state without interrupting an active effect animation.
    func updateInteraction(accessibilityLabel: String, enabled: Bool, action: @escaping () -> Void) {
        self.action = action
        isEnabled = enabled
        accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        self.accessibilityLabel = accessibilityLabel
    }

    override var intrinsicContentSize: CGSize {
        let width: CGFloat
        switch content {
        case .symbol: width = Self.height
        case .text: width = max(Self.height, ceil(label.intrinsicContentSize.width) + Self.horizontalInset * 2)
        }
        return CGSize(width: width, height: Self.height)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = bounds
        fallbackView.frame = rect
        if let host = borrowedHost {
            effectView.frame = convert(rect, to: host)
        } else {
            effectView.frame = rect
        }
        contentView.frame = rect
        label.frame = rect.insetBy(dx: Self.horizontalInset, dy: 0)
        imageView.frame = rect
        let radius = rect.height / 2
        fallbackView.layer.cornerRadius = radius
        effectView.layer.cornerRadius = radius
        effectView.clipsToBounds = true
    }

    /// Lend only the live UIView effect; the owner and its content remain stable.
    /// The caller must return it before destroying the host.
    @discardableResult
    func lendGlass(to host: UIView) -> Bool {
        guard borrowedHost == nil, effectView.superview === self, window != nil,
              host.window === window else { return false }
        let frame = effectView.convert(effectView.bounds, to: host)
        effectView.removeFromSuperview()
        host.addSubview(effectView)
        effectView.frame = frame
        borrowedHost = host
        return true
    }

    func returnGlass() {
        guard isGlassLent else { return }
        effectView.removeFromSuperview()
        insertSubview(effectView, aboveSubview: fallbackView)
        borrowedHost = nil
        effectView.frame = bounds
        setNeedsLayout()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let extraX = max(0, (Self.height - bounds.width) / 2)
        let extraY = max(0, (Self.height - bounds.height) / 2)
        return bounds.insetBy(dx: -extraX, dy: -extraY).contains(point)
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled else { return false }
        action?()
        return true
    }

    @objc private func activate() { guard isEnabled else { return }; action?() }
    @objc private func accessibilityChanged() { updateEffect() }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateEffect()
    }

    private func updateEffect() {
        let reduced = UIAccessibility.isReduceTransparencyEnabled
        fallbackView.isHidden = !reduced
        effectView.isHidden = reduced
        fallbackView.backgroundColor = glassTint ?? .secondarySystemBackground
        let foreground: UIColor = glassTint == nil ? .label : .white
        label.textColor = foreground
        imageView.tintColor = foreground
        alpha = isEnabled ? 1 : 0.45
        if #available(iOS 26.0, *) {
            // Same native effect construction as Telegram's GlassBackgroundView.
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = glassTint
            glass.isInteractive = cachedInteractive
            effectView.effect = glass
        } else {
            effectView.effect = UIBlurEffect(style: .systemThinMaterial)
            effectView.contentView.backgroundColor = glassTint?.withAlphaComponent(0.7)
        }
    }
}
