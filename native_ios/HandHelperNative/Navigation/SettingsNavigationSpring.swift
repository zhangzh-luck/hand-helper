import Foundation

/// Analytic damped spring in normalized navigation-progress units.
struct SettingsNavigationSpring {
    static let regular = Parameters(response: 0.3, damping: 1)
    static let release = Parameters(response: 0.3, damping: 0.85)
    static let tracking = Parameters(response: 0.08, damping: 0.85)
    struct Parameters { let response: CGFloat; let damping: CGFloat }
    var value: CGFloat
    var velocity: CGFloat = 0
    var target: CGFloat
    var parameters: Parameters = Self.regular

    mutating func advance(_ time: CGFloat) {
        guard time > 0, time.isFinite else { return }
        let omega = 2 * CGFloat.pi / parameters.response
        let x = value - target
        if parameters.damping >= 1 {
            let b = velocity + omega * x
            let decay = exp(-omega * time)
            value = target + (x + b * time) * decay
            velocity = (b - omega * (x + b * time)) * decay
        } else {
            let zeta = parameters.damping
            let wd = omega * sqrt(1 - zeta * zeta)
            let b = (velocity + zeta * omega * x) / wd
            let c = cos(wd * time), s = sin(wd * time)
            let decay = exp(-zeta * omega * time)
            value = target + decay * (x * c + b * s)
            velocity = decay * ((-x * wd * s + b * wd * c) - zeta * omega * (x * c + b * s))
        }
    }

    var settled: Bool { abs(value - target) < 0.0005 && abs(velocity) < 0.005 }
}
