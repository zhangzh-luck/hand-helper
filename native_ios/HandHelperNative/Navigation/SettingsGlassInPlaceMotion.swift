// Adapted from Telegram-iOS NavigationBarGlassAnimation.swift and
// NavigationTransitionSpring.swift, revision 4334a025cfdfcbf10ed5d98d5f07914797e7c19f.
// GPL-2.0-or-later. 2026-12-10: isolated the in-place geometry state from
// Display and ComponentFlow. SettingsNavigationSpring uses the same analytic solver.
import CoreGraphics

struct SettingsGlassInPlaceMotion {
    static let transition = SettingsNavigationSpring.Parameters(response: 0.416, damping: 0.75)
    static let materialize = SettingsNavigationSpring.Parameters(response: 0.416, damping: 1)
    static let blurRadius: CGFloat = 10

    private(set) var x: SettingsNavigationSpring
    private(set) var y: SettingsNavigationSpring
    private(set) var width: SettingsNavigationSpring
    private(set) var height: SettingsNavigationSpring

    init(frame: CGRect) {
        x = SettingsNavigationSpring(value: frame.minX, target: frame.minX)
        y = SettingsNavigationSpring(value: frame.minY, target: frame.minY)
        width = SettingsNavigationSpring(value: frame.width, target: frame.width)
        height = SettingsNavigationSpring(value: frame.height, target: frame.height)
    }

    var frame: CGRect {
        CGRect(x: x.value, y: y.value, width: max(0, width.value), height: max(0, height.value))
    }

    /// Retarget without resetting velocity, so a reversing transition takes over
    /// from the same displayed geometry as the previous frame.
    mutating func retarget(_ target: CGRect, reduceMotion: Bool) {
        let spring = reduceMotion ? Self.materialize : Self.transition
        x.target = target.minX; x.parameters = spring
        y.target = target.minY; y.parameters = spring
        width.target = target.width; width.parameters = spring
        height.target = target.height; height.parameters = spring
    }

    mutating func advance(_ time: CGFloat) {
        x.advance(time); y.advance(time); width.advance(time); height.advance(time)
    }

    var settled: Bool {
        func atRest(_ spring: SettingsNavigationSpring) -> Bool {
            abs(spring.value - spring.target) < 0.01 && abs(spring.velocity) < 0.1
        }
        return atRest(x) && atRest(y) && atRest(width) && atRest(height)
    }
}

/// Adapted from Telegram NavigationBarGlassPulse. The rising and falling
/// springs retain their velocities and use the upstream delays and parameters.
struct SettingsGlassPulse {
    private var rising = SettingsNavigationSpring(value: 0, target: 1,
        parameters: .init(response: 0.292, damping: 0.5))
    private var fallingWidth = SettingsNavigationSpring(value: 1, target: 1,
        parameters: .init(response: 0.416, damping: 0.5))
    private var fallingHeight = SettingsNavigationSpring(value: 1, target: 1,
        parameters: .init(response: 0.416, damping: 0.584))
    private var elapsed: CGFloat = 0
    private var startedWidth = false
    private var startedHeight = false
    private let maximum: CGSize

    init(size: CGSize) {
        func factor(_ length: CGFloat) -> CGFloat {
            length > 0 ? min((length + 16) / length, 1.2).squareRoot() : 1
        }
        maximum = CGSize(width: factor(size.width), height: factor(size.height))
    }

    var scale: CGSize {
        func factor(_ value: CGFloat, _ maximum: CGFloat) -> CGFloat {
            1 / maximum + (maximum - 1 / maximum) * value
        }
        return CGSize(width: factor(rising.value, maximum.width) * factor(fallingWidth.value, maximum.width),
                      height: factor(rising.value, maximum.height) * factor(fallingHeight.value, maximum.height))
    }

    mutating func advance(_ dt: CGFloat) {
        elapsed += dt
        if !startedHeight && elapsed >= 0.113 { startedHeight = true; fallingHeight.target = 0 }
        if !startedWidth && elapsed >= 0.142 { startedWidth = true; fallingWidth.target = 0 }
        rising.advance(dt); fallingHeight.advance(dt); fallingWidth.advance(dt)
    }

    var settled: Bool {
        func atRest(_ spring: SettingsNavigationSpring) -> Bool {
            abs(spring.value - spring.target) < 0.001 && abs(spring.velocity) < 0.01
        }
        return startedWidth && startedHeight && atRest(rising) && atRest(fallingWidth) && atRest(fallingHeight)
    }
}
