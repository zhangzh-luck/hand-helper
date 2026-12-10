import XCTest
import UIKit
@testable import HandHelperNative

final class SettingsGlassInPlaceMotionTests: XCTestCase {
    func testPulseStartsAndSettlesAtIdentity() {
        var pulse = SettingsGlassPulse(size: CGSize(width: 44, height: 44))
        XCTAssertEqual(pulse.scale.width, 1, accuracy: 0.0001)
        pulse.advance(0.05)
        XCTAssertGreaterThan(pulse.scale.height, 1)
        for _ in 0..<600 { pulse.advance(1.0 / 120) }
        XCTAssertTrue(pulse.settled)
        XCTAssertEqual(pulse.scale.width, 1, accuracy: 0.001)
        XCTAssertEqual(pulse.scale.height, 1, accuracy: 0.001)
    }
    func testRetargetKeepsCurrentGeometryAndVelocity() {
        let start = CGRect(x: 240, y: 0, width: 72, height: 44)
        var motion = SettingsGlassInPlaceMotion(frame: start)
        motion.retarget(CGRect(x: 268, y: 0, width: 44, height: 44), reduceMotion: false)
        motion.advance(0.05)
        let frame = motion.frame
        let velocity = motion.width.velocity
        motion.retarget(start, reduceMotion: false)
        XCTAssertEqual(motion.frame, frame)
        XCTAssertEqual(motion.width.velocity, velocity)
        for _ in 0..<600 { motion.advance(1.0 / 120) }
        XCTAssertTrue(motion.settled)
        XCTAssertEqual(motion.frame.width, start.width, accuracy: 0.01)
    }

    func testReduceMotionUsesOriginalMaterializeSpring() {
        var motion = SettingsGlassInPlaceMotion(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        motion.retarget(CGRect(x: 30, y: 0, width: 70, height: 44), reduceMotion: true)
        XCTAssertEqual(motion.width.parameters.response, 0.416, accuracy: 0.0001)
        XCTAssertEqual(motion.width.parameters.damping, 1, accuracy: 0.0001)
    }
}

@MainActor
final class SettingsGlassInPlaceAnimatorTests: XCTestCase {
    func testChangeAndStopRestoreFinalContentAndReturnGlass() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let capsule = SettingsGlassCapsule(frame: CGRect(x: 220, y: 10, width: 72, height: 44))
        let host = UIView(frame: window.bounds)
        window.addSubview(capsule)
        window.addSubview(host)
        capsule.update(content: .text("编辑"), accessibilityLabel: "编辑", tint: nil) {}
        capsule.layoutIfNeeded()
        XCTAssertTrue(capsule.lendGlass(to: host))
        let animator = SettingsGlassInPlaceAnimator(capsule: capsule)
        animator.change(content: .symbol("checkmark"), accessibilityLabel: "确认", tint: .systemPurple,
                        frame: CGRect(x: 248, y: 10, width: 44, height: 44), action: {})
        animator.stop()
        XCTAssertEqual(capsule.content, .symbol("checkmark"))
        XCTAssertFalse(capsule.isGlassLent)
        XCTAssertEqual(capsule.contentView.alpha, 1, accuracy: 0.001)
        XCTAssertFalse(capsule.isHidden)
    }
}
