import SwiftUI
import UIKit

/// One pan in finger space; positive translation moves toward the top of the page.
/// The offset/threshold model is informed by Telegram ProfilePull (GPL-2.0-or-later):
/// https://github.com/TelegramMessenger/Telegram-iOS/blob/4334a025cfdfcbf10ed5d98d5f07914797e7c19f/submodules/TelegramUI/Components/PeerInfo/ProfileModel/Sources/ProfilePull.swift
struct AccountAvatarPullSession {
    static let expandThreshold: CGFloat = 120
    static let collapseThreshold: CGFloat = 50
    static let releaseProjection: CGFloat = 0.2
    private(set) var didToggle = false
    private let start: CGFloat
    private var top: CGFloat = 0

    init(startOffset: CGFloat = 0, maxOffset: CGFloat = 0) {
        let end = max(0, maxOffset)
        if startOffset < 0 { start = -Self.inverseResistance(min(-startOffset, 300)) }
        else if startOffset > end { start = end + Self.inverseResistance(min(startOffset - end, 300)) }
        else { start = startOffset }
    }

    static func resistance(_ distance: CGFloat) -> CGFloat {
        let d = max(0, distance)
        return 0.55 * d / (1 + d / 600)
    }

    static func inverseResistance(_ distance: CGFloat) -> CGFloat {
        let d = max(0, distance)
        return d / max(0.55 - d / 600, 0.000001)
    }

    func pull(_ translation: CGFloat) -> CGFloat { translation - start + top }

    func offset(_ translation: CGFloat, expanded: Bool, maxOffset: CGFloat) -> CGFloat {
        let raw = -pull(translation)
        let end = max(0, maxOffset)
        if raw < 0 { return 0 }
        if expanded { return 0 }
        return raw > end ? end + Self.resistance(raw - end) : raw
    }

    mutating func move(_ translation: CGFloat, expanded: Bool) -> Bool? {
        let distance = pull(translation)
        let target: Bool?
        if !expanded && distance > Self.expandThreshold { target = true }
        else if expanded && distance < -Self.collapseThreshold { target = false }
        else { target = nil }
        if let target {
            didToggle = true
            if !target { top = start - translation }
        }
        return target
    }

    mutating func release(_ translation: CGFloat, velocity: CGFloat, expanded: Bool) -> Bool? {
        guard !didToggle else { return nil }
        let distance = pull(translation)
        guard expanded || distance >= 0 else { return nil }
        let projected = distance + Self.releaseProjection * velocity
        let target: Bool?
        if !expanded && distance > 0 && projected > 320 { target = true }
        else if expanded && distance < 0 && projected < -160 { target = false }
        else { target = nil }
        if target != nil { didToggle = true }
        return target
    }

}

/// Local to the settings header; the value is the position currently on screen,
/// not the target of an implicit SwiftUI animation.
@MainActor
final class AccountAvatarMotion: NSObject, ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    @Published private(set) var stretch: CGFloat = 0
    private(set) var stableExpanded = false
    private(set) var target: CGFloat = 0
    private(set) var velocity: CGFloat = 0
    private var link: CADisplayLink?
    private var previousTimestamp: CFTimeInterval?
    private(set) var isTrackingPull = false
    private let expandFeedback = UIImpactFeedbackGenerator(style: .rigid)
    private let collapseFeedback = UIImpactFeedbackGenerator(style: .soft)
    var onUpdate: ((CGFloat) -> Void)?

    static func dragResult(start: CGFloat, translation: CGFloat, distance: CGFloat = 140)
        -> (progress: CGFloat, remainingScroll: CGFloat) {
        let raw = start + translation / distance
        return (min(1, max(0, raw)), max(0, -raw * distance))
    }

    func begin() -> CGFloat {
        isTrackingPull = true
        expandFeedback.prepare()
        collapseFeedback.prepare()
        return progress
    }

    func trackStretch(_ translation: CGFloat) {
        stretch = min(18, max(0, translation) * 0.15)
    }

    func toggle(to expanded: Bool) {
        guard expanded != stableExpanded else { return }
        stableExpanded = expanded
        if expanded { expandFeedback.impactOccurred(intensity: 0.9) }
        else { collapseFeedback.impactOccurred(intensity: 0.6) }
        animate(to: expanded ? 1 : 0, initialVelocity: velocity)
    }

    func endPull() {
        isTrackingPull = false
        if link == nil { animate(to: stableExpanded ? 1 : 0, initialVelocity: velocity) }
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
        isTrackingPull = false
        stretch = 0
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
        guard abs(progress - target) > 0.0001 || stretch > 0.01 else {
            velocity = 0
            setProgress(target)
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        defer { previousTimestamp = link.timestamp }
        guard let previousTimestamp else { return }
        let dt = CGFloat(min(1.0 / 30.0, max(0, link.timestamp - previousTimestamp)))
        if !isTrackingPull { stretch *= exp(-14 * dt) }
        // A short damped spring; the coordinator owns the live value so a new
        // gesture can interrupt without reading the previous target as a position.
        let acceleration = (target - progress) * 260 - velocity * 26
        velocity += acceleration * dt
        let next = progress + velocity * dt
        setProgress(min(1, max(0, next)))
        if abs(target - progress) < 0.001 && abs(velocity) < 0.01 && (isTrackingPull || stretch < 0.01) {
            setProgress(target)
            if !isTrackingPull { stretch = 0 }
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
        isTrackingPull = false
        stretch = 0
        velocity = 0
        target = stableExpanded ? 1 : 0
        setProgress(target)
    }

    deinit { link?.invalidate() }
}
