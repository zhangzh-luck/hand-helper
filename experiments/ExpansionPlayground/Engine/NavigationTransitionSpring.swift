// Adapted from Telegram-iOS 4334a025cfdfcbf10ed5d98d5f07914797e7c19f. GPL-2.0-or-later. See README.md.
import Foundation

/// The springs UIKit runs a navigation push or pop on, in units of transition progress
/// (`_UIFluidParallaxTransitionSettings`, UIKitCore 26.0 through 27.0; see
/// docs/superpowers/specs/2026-10-13-native-navigation-screen-transition-re.md). UIKit runs them in process and sets
/// the screens' frames every frame, and so does the navigation container.
public struct NavigationTransitionSpring: Equatable {
    public let dampingRatio: CGFloat
    public let response: CGFloat

    public init(dampingRatio: CGFloat, response: CGFloat) {
        self.dampingRatio = dampingRatio
        self.response = response
    }

    /// SwiftUI's `Spring(duration:bounce:)` (SwiftUICore 27 `Spring.init` 0x1c71909ac): response = duration,
    /// dampingRatio = 1 - bounce for a bounce in 0...1 (exactly 1 for 0), 1 / (1 + bounce) below 0.
    public init(duration: CGFloat, bounce: CGFloat) {
        self.response = duration
        if bounce >= 0.0 {
            self.dampingRatio = bounce == 0.0 ? 1.0 : 1.0 - bounce
        } else {
            self.dampingRatio = 1.0 / (1.0 + bounce)
        }
    }

    /// A tap push or pop: critically damped, 99% there after about 0.32 s.
    public static let noninteractive = NavigationTransitionSpring(dampingRatio: 1.0, response: 0.3)
    /// A released swipe finishing or cancelling; it carries the finger's velocity.
    public static let interactive = NavigationTransitionSpring(dampingRatio: 0.85, response: 0.3)
    /// Follows the finger while it drags.
    public static let tracking = NavigationTransitionSpring(dampingRatio: 0.85, response: 0.08)

    /// As UIKit hands it to Core Animation, with mass 1.
    public var stiffness: CGFloat {
        let omega = 2.0 * CGFloat.pi / self.response
        return omega * omega
    }

    public var damping: CGFloat {
        return 2.0 * self.dampingRatio * self.stiffness.squareRoot()
    }

    /// The state `time` seconds later, moving toward `target`: the exact solution of the damped oscillator, so the
    /// result does not depend on how the time is split into frames.
    public func advance(value: CGFloat, velocity: CGFloat, target: CGFloat, time: CGFloat) -> (value: CGFloat, velocity: CGFloat) {
        let omega = 2.0 * CGFloat.pi / self.response
        let x0 = value - target
        if self.dampingRatio < 1.0 {
            let zeta = self.dampingRatio
            let omegaD = omega * (1.0 - zeta * zeta).squareRoot()
            let decay = exp(-zeta * omega * time)
            let a = x0
            let b = (velocity + zeta * omega * x0) / omegaD
            let cosine = cos(omegaD * time)
            let sine = sin(omegaD * time)
            let x = decay * (a * cosine + b * sine)
            let v = decay * ((b * omegaD - zeta * omega * a) * cosine - (a * omegaD + zeta * omega * b) * sine)
            return (target + x, v)
        } else {
            // Critically damped. UIKit uses exactly 1.0, and Core Animation renders anything above 1 the same way.
            let decay = exp(-omega * time)
            let a = x0
            let b = velocity + omega * x0
            return (target + (a + b * time) * decay, (b - omega * (a + b * time)) * decay)
        }
    }
}
