import XCTest
@testable import HandHelperNative

final class SettingsNavigationSpringTests: XCTestCase {
    func testRetargetPreservesPositionAndVelocity() {
        var spring = SettingsNavigationSpring(value: 0.25, velocity: 0.8, target: 1)
        spring.advance(0.02)
        let position = spring.value, velocity = spring.velocity
        spring.target = 0
        spring.parameters = SettingsNavigationSpring.release
        XCTAssertEqual(spring.value, position)
        XCTAssertEqual(spring.velocity, velocity)
        for _ in 0..<400 { spring.advance(1.0 / 120) }
        XCTAssertTrue(spring.settled)
        XCTAssertEqual(spring.value, 0, accuracy: 0.001)
    }

    func testInitialVelocityAffectsRelease() {
        var slow = SettingsNavigationSpring(value: 0.4, target: 1, parameters: SettingsNavigationSpring.release)
        var fast = SettingsNavigationSpring(value: 0.4, velocity: 1.5, target: 1, parameters: SettingsNavigationSpring.release)
        slow.advance(0.02)
        fast.advance(0.02)
        XCTAssertGreaterThan(fast.value, slow.value)
    }
}
