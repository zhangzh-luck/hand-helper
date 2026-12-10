// Geometric portion adapted from Telegram-iOS NavigationBarInPlaceAnimation.swift,
// revision 4334a025cfdfcbf10ed5d98d5f07914797e7c19f, GPL-2.0-or-later.
// 2026-12-10: standalone CADisplayLink replaces SharedDisplayLinkDriver.
import UIKit

@MainActor
final class SettingsGlassInPlaceAnimator {
    private weak var capsule: SettingsGlassCapsule?
    private var motion: SettingsGlassInPlaceMotion
    private var pulse: SettingsGlassPulse?
    private var displayLink: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private var completion: (() -> Void)?
    private struct LeavingContent {
        let view: UIView
        var appearance: SettingsNavigationSpring
    }
    private var leaving: [LeavingContent] = []
    private var appearance = SettingsNavigationSpring(value: 0, target: 0,
                                                       parameters: SettingsGlassInPlaceMotion.materialize)
    private var tintProgress = SettingsNavigationSpring(value: 1, target: 1,
        parameters: .init(response: 0.1, damping: 1))
    private var tintFrom: UIColor = .clear
    private var tintTo: UIColor = .clear
    private var finalTint: UIColor?
    private var tintChanging = false
    private var targetVisible = true
    private var visibility = SettingsNavigationSpring(value: 0, target: 0,
                                                       parameters: SettingsGlassInPlaceMotion.materialize)
    private lazy var target = DisplayLinkTarget(owner: self)
    var isAnimating: Bool { displayLink != nil }

    /// Synchronize before the owning HostingController is lent to a page transition.
    func finishForPageTransition() {
        guard isAnimating else { return }
        guard let capsule else { stop(); return }
        capsule.transform = .identity
        capsule.frame = CGRect(x: motion.x.target, y: motion.y.target,
                               width: max(0, motion.width.target), height: max(0, motion.height.target))
        stop()
    }

    init(capsule: SettingsGlassCapsule) {
        self.capsule = capsule
        motion = SettingsGlassInPlaceMotion(frame: capsule.frame)
        finalTint = capsule.glassTint
    }

    /// Keeps the glass and the real content container alive when Edit becomes Done.
    func change(content: SettingsGlassCapsule.Content, accessibilityLabel: String,
                tint: UIColor?, enabled: Bool = true, frame: CGRect,
                action: @escaping () -> Void, completion: (() -> Void)? = nil) {
        guard let capsule else { return }
        capsule.layoutIfNeeded()
        if let old = capsule.contentView.snapshotView(afterScreenUpdates: false) {
            old.frame = capsule.contentView.frame
            old.isUserInteractionEnabled = false
            old.accessibilityElementsHidden = true
            capsule.insertSubview(old, aboveSubview: capsule.contentView)
            var oldAppearance = appearance
            oldAppearance.target = 1
            oldAppearance.parameters = SettingsGlassInPlaceMotion.materialize
            leaving.append(LeavingContent(view: old, appearance: oldAppearance))
        }
        tintFrom = capsule.glassTint ?? .clear
        tintTo = tint ?? .clear
        finalTint = tint
        tintChanging = true
        tintProgress = SettingsNavigationSpring(value: 0, target: 1,
                                                parameters: .init(response: 0.1, damping: 1))
        capsule.update(content: content, accessibilityLabel: accessibilityLabel,
                       tint: capsule.glassTint, enabled: enabled, action: action)
        appearance = SettingsNavigationSpring(value: 1, target: 0,
                                              parameters: SettingsGlassInPlaceMotion.materialize)
        retarget(frame: frame, completion: completion)
        if UIAccessibility.isReduceMotionEnabled { finishContent() }
    }

    /// Provides insertion and removal for the cancel capsule without replacing it.
    func setVisible(_ visible: Bool, frame: CGRect, completion: (() -> Void)? = nil) {
        guard let capsule else { return }
        targetVisible = visible
        capsule.isUserInteractionEnabled = visible
        capsule.accessibilityElementsHidden = !visible
        if visible && capsule.isHidden && displayLink == nil {
            visibility = SettingsNavigationSpring(value: 1, target: 1,
                                                   parameters: SettingsGlassInPlaceMotion.materialize)
        }
        if visible { capsule.isHidden = false }
        capsule.setTransitionVisible(visible, animated: true)
        visibility.target = visible ? 0 : 1
        visibility.parameters = SettingsGlassInPlaceMotion.materialize
        retarget(frame: frame, completion: completion)
        if UIAccessibility.isReduceMotionEnabled {
            visibility.value = visibility.target
            capsule.isHidden = !visible
        }
    }

    func retarget(frame: CGRect, completion: (() -> Void)? = nil) {
        self.completion = completion
        if displayLink == nil, let capsule {
            capsule.transform = .identity
            motion = SettingsGlassInPlaceMotion(frame: capsule.frame)
        }
        motion.retarget(frame, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        if UIAccessibility.isReduceMotionEnabled {
            stop()
            capsule?.frame = frame
            motion = SettingsGlassInPlaceMotion(frame: frame)
            completion?()
            self.completion = nil
            return
        }
        pulse = SettingsGlassPulse(size: frame.size)
        guard displayLink == nil else { return }
        lastTime = nil
        let link = CADisplayLink(target: target, selector: #selector(DisplayLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTime = nil
        completion = nil
        pulse = nil
        capsule?.transform = .identity
        capsule?.finishGlassTransition()
        capsule?.returnGlass()
        finishContent()
    }

    private func tick(_ link: CADisplayLink) {
        guard let capsule else { stop(); return }
        let dt = max(0, link.timestamp - (lastTime ?? link.timestamp))
        lastTime = link.timestamp
        motion.advance(CGFloat(dt))
        pulse?.advance(CGFloat(dt))
        appearance.advance(CGFloat(dt))
        visibility.advance(CGFloat(dt))
        tintProgress.advance(CGFloat(dt))
        capsule.transform = .identity
        capsule.frame = motion.frame
        capsule.setNeedsLayout()
        capsule.layoutIfNeeded()
        if let scale = pulse?.scale { capsule.transform = CGAffineTransform(scaleX: scale.width, y: scale.height) }
        renderContent(capsule, dt: CGFloat(dt))
        if motion.settled && (pulse?.settled ?? true) && appearance.settled && visibility.settled && tintProgress.settled && leaving.isEmpty {
            let end = completion
            capsule.transform = .identity
            capsule.frame = CGRect(x: motion.x.target, y: motion.y.target,
                                   width: max(0, motion.width.target), height: max(0, motion.height.target))
            stop()
            end?()
        }
    }

    private func renderContent(_ capsule: SettingsGlassCapsule, dt: CGFloat) {
        for index in leaving.indices { leaving[index].appearance.advance(dt) }
        for item in leaving { render(item.view, appearance: item.appearance.value) }
        leaving.removeAll { item in
            guard item.appearance.settled else { return false }
            item.view.removeFromSuperview()
            return true
        }
        render(capsule.contentView, appearance: max(appearance.value, visibility.value))
        if tintChanging {
            let color = blended(tintFrom, tintTo, tintProgress.value, traits: capsule.traitCollection)
            capsule.updateAnimatedTint(color.cgColor.alpha < 0.001 ? nil : color)
        }
        capsule.alpha = (capsule.isEnabled ? 1 : 0.45) * (1 - min(1, max(0, visibility.value)))
    }

    private func render(_ view: UIView, appearance: CGFloat) {
        let a = min(1, max(0, appearance))
        let reduce = UIAccessibility.isReduceMotionEnabled
        let width = max(1, view.bounds.width), height = max(1, view.bounds.height)
        let sx = reduce ? 1 : 1 + a * (min(1.2, (width + 16) / width) - 1)
        let sy = reduce ? 1 : 1 + a * (min(1.2, (height + 16) / height) - 1)
        view.alpha = 1 - a
        view.transform = CGAffineTransform(scaleX: sx, y: sy)
        if #available(iOS 26.0, *) { _ = TGESetContentBlur(view.layer, reduce ? 0 : 10 * a) }
    }

    private func blended(_ from: UIColor, _ to: UIColor, _ progress: CGFloat, traits: UITraitCollection) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard from.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a),
              to.resolvedColor(with: traits).getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return to }
        let t = min(1, max(0, progress))
        return UIColor(red: r + (r2-r)*t, green: g + (g2-g)*t, blue: b + (b2-b)*t, alpha: a + (a2-a)*t)
    }

    private func finishContent() {
        leaving.forEach { $0.view.removeFromSuperview() }
        leaving.removeAll()
        capsule?.clearContentEffects()
        capsule?.updateAnimatedTint(finalTint)
        tintChanging = false
        capsule?.alpha = capsule?.isEnabled == false ? 0.45 : 1
        capsule?.isHidden = !targetVisible
    }

    deinit { displayLink?.invalidate() }

    @MainActor
    private final class DisplayLinkTarget: NSObject {
        weak var owner: SettingsGlassInPlaceAnimator?
        init(owner: SettingsGlassInPlaceAnimator) { self.owner = owner }
        @objc func tick(_ link: CADisplayLink) { owner?.tick(link) }
    }
}
