import SwiftUI
import UIKit

/// Local to the settings header; the value is the position currently on screen,
/// not the target of an implicit SwiftUI animation.
@MainActor
final class AccountAvatarMotion: NSObject, ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    private(set) var stableExpanded = false
    private(set) var target: CGFloat = 0
    private(set) var velocity: CGFloat = 0
    private var link: CADisplayLink?
    private var previousTimestamp: CFTimeInterval?
    private let expandFeedback = UIImpactFeedbackGenerator(style: .rigid)
    private let collapseFeedback = UIImpactFeedbackGenerator(style: .soft)
    var onUpdate: ((CGFloat) -> Void)?

    static func dragResult(start: CGFloat, translation: CGFloat, distance: CGFloat = 140)
        -> (progress: CGFloat, remainingScroll: CGFloat) {
        let raw = start + translation / distance
        return (min(1, max(0, raw)), max(0, -raw * distance))
    }

    func begin() -> CGFloat {
        stop()
        expandFeedback.prepare()
        collapseFeedback.prepare()
        return progress
    }

    func drag(to value: CGFloat) {
        velocity = 0
        setProgress(min(1, max(0, value)))
    }

    func finish(startedExpanded: Bool, start: CGFloat, fingerVelocity: CGFloat) {
        let changed = abs(progress - start) >= AccountAvatarSnap.minimumDrag
        let projection = changed ? min(0.2, max(-0.2, fingerVelocity * 0.00015)) : 0
        let expanded: Bool
        if !changed { expanded = startedExpanded }
        else if startedExpanded { expanded = progress + projection > AccountAvatarSnap.collapseThreshold }
        else { expanded = progress + projection >= AccountAvatarSnap.expandThreshold }
        if expanded != startedExpanded {
            if expanded { expandFeedback.impactOccurred(intensity: 0.9) }
            else { collapseFeedback.impactOccurred(intensity: 0.6) }
        }
        stableExpanded = expanded
        animate(to: expanded ? 1 : 0, initialVelocity: fingerVelocity / 140)
    }

    func collapseForEditing() {
        stableExpanded = false
        animate(to: 0, initialVelocity: 0)
    }

    func expandFromTap() {
        stableExpanded = true
        animate(to: 1, initialVelocity: 0)
    }

    private func animate(to target: CGFloat, initialVelocity: CGFloat) {
        stop()
        self.target = target
        velocity = min(6, max(-6, initialVelocity))
        guard abs(progress - target) > 0.0001 else { setProgress(target); return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        defer { previousTimestamp = link.timestamp }
        guard let previousTimestamp else { return }
        let dt = CGFloat(min(1.0 / 30.0, max(0, link.timestamp - previousTimestamp)))
        // A short damped spring; the coordinator owns the live value so a new
        // gesture can interrupt without reading the previous target as a position.
        let acceleration = (target - progress) * 260 - velocity * 26
        velocity += acceleration * dt
        let next = progress + velocity * dt
        setProgress(min(1, max(0, next)))
        if abs(target - progress) < 0.001 && abs(velocity) < 0.01 {
            setProgress(target)
            stop()
        }
    }

    private func setProgress(_ value: CGFloat) {
        guard value != progress else { return }
        progress = value
        onUpdate?(value)
    }

    func stop() {
        link?.invalidate()
        link = nil
        previousTimestamp = nil
    }

    func settleForDisappearance() {
        stop()
        velocity = 0
        target = stableExpanded ? 1 : 0
        setProgress(target)
    }

    deinit { link?.invalidate() }
}
