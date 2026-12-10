import XCTest
import CoreGraphics
@testable import HandHelperNative

final class TelegramProfileIntegrationTests: XCTestCase {
    func testPullCanExpandThenReverseIntoScrollWithoutJump() {
        var pull = ProfilePull(startOffset: 0, maxOffset: 800)
        XCTAssertEqual(pull.move(translation: 130, isExpanded: false).toggle, .expand)
        let expanded = pull.move(translation: 30, isExpanded: true)
        XCTAssertLessThanOrEqual(expanded.offset, 0)
        XCTAssertEqual(pull.move(translation: -60, isExpanded: true).toggle, .collapse)
        let scrolling = pull.move(translation: -90, isExpanded: false)
        XCTAssertGreaterThan(scrolling.offset, 0)
    }

    func testReaimedExpansionKeepsSpringVelocity() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.animate(.expand, to: 1, .spring(0.38, bounce: 0.3))
        motion.step(1.0 / 60.0)
        let value = motion.value(.expand)
        let velocity = motion.velocity(.expand)
        XCTAssertGreaterThan(velocity, 0)
        motion.animate(.expand, to: 0, .spring(0.42, bounce: 0.3))
        XCTAssertEqual(motion.value(.expand), value)
        XCTAssertEqual(motion.velocity(.expand), velocity)
    }
}
