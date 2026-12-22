// Adapted from TelegramMessenger/Telegram-iOS (GPL-2.0-or-later)
// 4334a025cfdfcbf10ed5d98d5f07914797e7c19f
// TabBarUI: TabBarController.updateSelectedIndex, TabBarContollerNode.setCurrentController
// Display: CAAnimationUtils (short spring timing function and frame-rate preference).
import UIKit

@MainActor
final class TelegramTabTransition: NSObject, UIViewControllerAnimatedTransitioning {
    private static let fade = 0.10
    private static let recovery = 0.15
    private static let scaleKey = "HandHelper.tab.scale"
    private static let fadeKey = "HandHelper.tab.fade"

    private weak var tabs: UITabBarController?
    private weak var recoveringLayer: CALayer?
    private var commit: ((Bool) -> Void)?
    private var superseded = false
    var onCancellation: ((UIViewController) -> Void)?

    init(tabs: UITabBarController) {
        self.tabs = tabs
    }

    static func canAnimate(from: UIViewController, to: UIViewController, roots: [UIViewController],
                           width: UIUserInterfaceSizeClass, reduceMotion: Bool) -> Bool {
        width == .compact && !reduceMotion && from !== to &&
        roots.contains { $0 === from } && roots.contains { $0 === to } &&
        (from as? SettingsNavigationController)?.isShowingSecondaryPage != true &&
        (to as? SettingsNavigationController)?.isShowingSecondaryPage != true
    }

    static func scale(height: CGFloat) -> CGFloat {
        height.isFinite && height > 3 ? (height - 3) / height : 0.998
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        Self.fade + Self.recovery
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        guard !superseded, let from = context.viewController(forKey: .from),
              let to = context.viewController(forKey: .to), from !== to,
              let old = context.view(forKey: .from), let new = context.view(forKey: .to),
              old !== new else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        let scale = Self.scale(height: old.frame.height)
        new.frame = context.finalFrame(for: to)
        container.addSubview(new)
        let originalGroupOpacity = new.layer.allowsGroupOpacity
        recoveringLayer = new.layer

        // Consume this closure before calling UIKit: completion can synchronously
        // reenter selection. A late fade callback must never clean up a later tab.
        commit = { [weak self] finished in
            let roots = self?.tabs?.viewControllers ?? []
            let accepted = finished && !context.transitionWasCancelled &&
                roots.contains { $0 === to } && context.viewController(forKey: .to) === to
            old.layer.removeAnimation(forKey: Self.scaleKey)
            new.layer.removeAnimation(forKey: Self.fadeKey)
            new.layer.allowsGroupOpacity = originalGroupOpacity
            if accepted {
                if old.superview === container, context.viewController(forKey: .from) === from,
                   context.view(forKey: .from) === old, old !== self?.tabs?.selectedViewController?.viewIfLoaded {
                    old.removeFromSuperview()
                }
            } else {
                new.layer.removeAnimation(forKey: Self.scaleKey)
                if new.superview === container, context.view(forKey: .to) === new {
                    new.removeFromSuperview()
                }
            }
            context.completeTransition(accepted)
            if !accepted { self?.onCancellation?(to) }
        }

        // Only presentation values change. The model transform and opacity stay intact.
        let fps = Float(container.window?.screen.maximumFramesPerSecond ?? 60)
        let outgoing = Self.zoom(from: 1, to: scale, duration: 0.12, fps: fps)
        outgoing.isRemovedOnCompletion = false
        outgoing.fillMode = .forwards
        old.layer.add(outgoing, forKey: Self.scaleKey)

        let incoming = Self.zoom(from: scale, to: 1, duration: Self.recovery, fps: fps)
        incoming.beginTime = new.layer.convertTime(CACurrentMediaTime(), from: nil) + Self.fade
        incoming.fillMode = .both
        new.layer.add(incoming, forKey: Self.scaleKey)

        // Telegram commits the hierarchy at full opacity. The remaining 150 ms
        // run on the destination layer without keeping UIKit's selection locked.
        new.layer.allowsGroupOpacity = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Self.fade
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.async { self?.complete(true) }
        }
        new.layer.add(fade, forKey: Self.fadeKey)
        CATransaction.commit()
    }

    private static func zoom(from: CGFloat, to: CGFloat, duration: Double, fps: Float) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "transform.scale")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.380, 0.700, 0.125, 1.000)
        if fps > 61 {
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: fps, preferred: fps)
        }
        return animation
    }

    private func complete(_ finished: Bool) {
        let pending = commit
        commit = nil
        pending?(finished)
    }

    func finishBeforeNextSelection() {
        guard !superseded else { return }
        superseded = true
        recoveringLayer?.removeAnimation(forKey: Self.scaleKey)
        complete(true)
    }

    func animationEnded(_ transitionCompleted: Bool) {
        complete(transitionCompleted)
    }
}
