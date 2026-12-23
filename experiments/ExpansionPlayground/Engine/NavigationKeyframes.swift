// Adapted from Telegram-iOS 4334a025cfdfcbf10ed5d98d5f07914797e7c19f. GPL-2.0-or-later. See README.md.
import Foundation
import UIKit

/// When a bake's animations begin.
public enum NavigationKeyframeOrigin: Equatable {
    /// At the commit that carries them: `beginTime` is left for Core Animation to resolve, on the same origin as every
    /// other animation added in that turn.
    case atCommit
    /// At this media time (`CACurrentMediaTime()`'s clock).
    case explicit(Double)
}

/// The samples one bake takes and how its animations are timed. Sample times are seconds of animation time from the
/// origin. Under Slow Animations each animation keeps that logical duration and runs at `speed = 1 / factor`, as
/// `CAAnimationUtils` does (and CoreList: CLAUDE.md, "Slow Animations reaches the emitted animation as speed").
public struct NavigationKeyframeTiming: Equatable {
    public static let samplesPerSecond: Double = 120.0

    public let origin: NavigationKeyframeOrigin
    public let duration: Double
    public let factor: Double
    public let sampleTimes: [Double]

    public init(origin: NavigationKeyframeOrigin, duration: Double, factor: Double) {
        self.origin = origin
        self.duration = max(0.0, duration)
        self.factor = factor > 0.0 ? factor : 1.0
        var sampleTimes: [Double] = []
        let count = Int((self.duration * NavigationKeyframeTiming.samplesPerSecond).rounded(.up))
        for i in 0 ..< count {
            sampleTimes.append(Double(i) / NavigationKeyframeTiming.samplesPerSecond)
        }
        sampleTimes.append(self.duration)
        self.sampleTimes = sampleTimes
    }

    public func withOrigin(_ origin: NavigationKeyframeOrigin) -> NavigationKeyframeTiming {
        return NavigationKeyframeTiming(origin: origin, duration: self.duration, factor: self.factor)
    }

    /// The same origin and factor, cut (or extended) to `duration`.
    public func withDuration(_ duration: Double) -> NavigationKeyframeTiming {
        return NavigationKeyframeTiming(origin: self.origin, duration: duration, factor: self.factor)
    }
}

/// One property's keyframes: `values[i]` at `timing.sampleTimes[i]`, linear between them.
public func makeNavigationKeyframeAnimation(keyPath: String, values: [Any], timing: NavigationKeyframeTiming, layer: CALayer, maximumFPS: Int) -> CAKeyframeAnimation {
    let animation = CAKeyframeAnimation(keyPath: keyPath)
    let duration = max(timing.duration, 1.0 / NavigationKeyframeTiming.samplesPerSecond)
    animation.values = values
    animation.keyTimes = timing.sampleTimes.map { NSNumber(value: min(1.0, $0 / duration)) }
    animation.calculationMode = .linear
    animation.duration = duration
    animation.speed = Float(1.0 / timing.factor)
    animation.fillMode = .both
    animation.isRemovedOnCompletion = true
    if case let .explicit(time) = timing.origin {
        animation.beginTime = layer.convertTime(time, from: nil)
    }
    if #available(iOS 15.0, *), maximumFPS >= 80 {
        // UIKit's push/pop runs at this range (screen RE notes §4); ProMotion caps app-driven refresh otherwise.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80.0, maximum: Float(maximumFPS), preferred: 0.0)
    }
    return animation
}

/// Adds `values` on `layer` under `key`. Core Animation never runs an animation whose values are all equal, so then
/// nothing is added and an old animation under `key` is removed. The model value is the caller's to set. `owner` stamps
/// the animation for `removeNavigationKeyframes(from:key:owner:)`.
public func addNavigationKeyframes(to layer: CALayer, key: String, keyPath: String, values: [Any], timing: NavigationKeyframeTiming, maximumFPS: Int, owner: Int? = nil) {
    guard let first = values.first as AnyObject?, values.contains(where: { !($0 as AnyObject).isEqual(first) }) else {
        layer.removeAnimation(forKey: key)
        return
    }
    let animation = makeNavigationKeyframeAnimation(keyPath: keyPath, values: values, timing: timing, layer: layer, maximumFPS: maximumFPS)
    if let owner {
        animation.setValue(NSNumber(value: owner), forKey: navigationKeyframeOwnerKey)
    }
    layer.add(animation, forKey: key)
}

private let navigationKeyframeOwnerKey = "navigationKeyframeOwner"

/// Removes the animation under `key` only if `owner` added it: a layer can pass from one transition to the next, and the
/// next one's keyframes are not the old one's to remove.
public func removeNavigationKeyframes(from layer: CALayer, key: String, owner: Int) {
    if let stamp = layer.animation(forKey: key)?.value(forKey: navigationKeyframeOwnerKey) as? NSNumber, stamp.intValue == owner {
        layer.removeAnimation(forKey: key)
    }
}
