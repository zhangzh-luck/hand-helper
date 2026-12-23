// Touch adapter for the Playground. The shield only covers a moving detail.
import UIKit

@MainActor
final class ExpansionInput: UIView, UIGestureRecognizerDelegate {
    private weak var engine: ExpansionCoordinator?
    private let pan = UIPanGestureRecognizer()
    private var finger: UITouch?
    private var start = CGPoint.zero
    private var moved = false
    private var lastY: CGFloat = 0
    private var lastTime: TimeInterval = 0
    private var speed: CGFloat = 0
    private var ownsPan = false

    func attach(to engine: ExpansionCoordinator) {
        self.engine = engine
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.addTarget(self, action: #selector(panned))
        superview?.addGestureRecognizer(pan)
    }

    func detach() {
        engine = nil
        finger = nil
        pan.view?.removeGestureRecognizer(pan)
    }

    // Take ownership on touch-down. Waiting for UIKit's pan threshold would
    // allow a short closing leg to finish underneath a stationary finger.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let touch = touches.first, let engine else { return }
        start = touch.location(in: superview)
        guard engine.beginDrag(at: start) else { return }
        finger = touch
        moved = false
        lastY = start.y
        lastTime = touch.timestamp
        speed = 0
    }

    private func sample(_ touch: UITouch) {
        let point = touch.location(in: superview)
        let dt = touch.timestamp - lastTime
        if dt > 0 {
            if dt > 0.08 { speed = 0 }
            else if point.y != lastY { speed = (point.y - lastY) / dt }
            lastY = point.y
            lastTime = touch.timestamp
        }
        if abs(point.y - start.y) > 3 { moved = true }
        if moved { engine?.drag(by: point.y - start.y) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let finger, touches.contains(finger) { sample(finger) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        sample(finger)
        self.finger = nil
        engine?.endDrag(velocity: speed, tap: !moved)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        self.finger = nil
        engine?.endDrag(velocity: 0, cancelled: true)
    }

    // When settled, let the actual detail handle taps and scrolling.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard engine?.phase == .open else { return false }
        var child = touch.view
        while let view = child, view !== superview {
            if let scroll = view as? UIScrollView,
               scroll.contentOffset.y > -scroll.adjustedContentInset.top { return false }
            child = view.superview
        }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan else { return true }
        let v = pan.velocity(in: pan.view)
        return engine?.phase == .open && v.y > abs(v.x)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other === (other.view as? UIScrollView)?.panGestureRecognizer
    }

    @objc private func panned() {
        switch pan.state {
        case .began:
            ownsPan = engine?.beginDrag(at: pan.location(in: pan.view)) == true
            pan.setTranslation(.zero, in: pan.view)
        case .changed:
            if ownsPan { engine?.drag(by: pan.translation(in: pan.view).y) }
        case .ended, .cancelled, .failed:
            guard ownsPan else { return }
            ownsPan = false
            engine?.endDrag(velocity: pan.velocity(in: pan.view).y, cancelled: pan.state != .ended)
        default: break
        }
    }
}
