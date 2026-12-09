import XCTest
@testable import HandHelperNative

final class SettingsTransitionStateTests: XCTestCase {
    func testPushAndCancelledInteractivePopPreserveStack() throws {
        let root = UUID(), page = UUID()
        var state = SettingsTransitionState(root: root)
        let push = try XCTUnwrap(state.beginPush(page))
        XCTAssertTrue(state.finish(id: push, completed: true))
        let pop = try XCTUnwrap(state.beginPop(interactive: true))
        state.updateInteractive(id: pop, translation: 90, width: 300)
        XCTAssertEqual(state.shouldCompleteInteractive(id: pop, velocity: 0, width: 300, cancelled: true), false)
        XCTAssertTrue(state.finish(id: pop, completed: false))
        XCTAssertEqual(state.stack, [root, page])
    }

    func testMultilevelPopAndStaleCompletion() throws {
        let root = UUID(), first = UUID(), second = UUID()
        var state = SettingsTransitionState(root: root)
        let firstPush = try XCTUnwrap(state.beginPush(first))
        XCTAssertNil(state.beginPush(second))
        XCTAssertTrue(state.finish(id: firstPush, completed: true))
        let secondPush = try XCTUnwrap(state.beginPush(second))
        XCTAssertFalse(state.finish(id: firstPush, completed: true))
        XCTAssertTrue(state.finish(id: secondPush, completed: true))
        let pop = try XCTUnwrap(state.beginPop(interactive: true))
        state.updateInteractive(id: pop, translation: 120, width: 300)
        XCTAssertEqual(state.shouldCompleteInteractive(id: pop, velocity: 300, width: 300, cancelled: false), true)
        XCTAssertTrue(state.finish(id: pop, completed: true))
        XCTAssertEqual(state.stack, [root, first])
    }
}
