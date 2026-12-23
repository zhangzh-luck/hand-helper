import UIKit
import XCTest
@testable import ExpansionPlayground

@MainActor
private final class Fixture {
    let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let slot = UIView(frame: CGRect(x: 25, y: 120, width: 320, height: 180))
    let source = UIButton(frame: CGRect(x: 24, y: 10, width: 90, height: 140))
    let destination = UIView()
    let original = CGRect(x: 24, y: 10, width: 90, height: 140)
    let mask = CALayer()
    let engine: ExpansionCoordinator
    let target = CGRect(x: 20, y: 182, width: 350, height: 480)

    init(reduced: Bool, now: @escaping () -> CFTimeInterval = { CACurrentMediaTime() }) {
        engine = ExpansionCoordinator(now: now, reduceMotion: { reduced })
        container.bounds.origin = CGPoint(x: 4, y: 8)
        container.addSubview(slot)
        slot.addSubview(UIView())
        slot.addSubview(source)
        slot.addSubview(UIView())
        source.layer.cornerRadius = 8
        source.alpha = 0.8
        source.layer.mask = mask
    }

    @discardableResult
    func present(full: Bool = false) -> Bool {
        engine.present(in: container, source: source, destination: destination,
                       target: full ? container.bounds : target, radius: full ? 0 : 22)
    }

    func checkRestored() {
        XCTAssertEqual(engine.phase, .idle)
        XCTAssertEqual(container.subviews.count, 1)
        XCTAssertTrue(source.superview === slot)
        XCTAssertEqual(slot.subviews.firstIndex(of: source), 1)
        XCTAssertTrue(source.layer.mask === mask)
        XCTAssertEqual(source.frame, original)
        XCTAssertFalse(source.isHidden)
        XCTAssertEqual(source.alpha, 0.8, accuracy: 0.001)
        XCTAssertEqual(source.transform, .identity)
        XCTAssertEqual(source.layer.cornerRadius, 8)
        XCTAssertNil(destination.superview)
        XCTAssertEqual(destination.frame, .zero)
        XCTAssertFalse(source.layer.animationKeys()?.contains { $0.hasPrefix("playground.expansion.") } ?? false)
    }
}

final class ExpansionLifecycleTests: XCTestCase {
    @MainActor
    func testRepeatedRedirectKeepsSpringState() throws {
        for full in [false, true] {
            var time = CACurrentMediaTime()
            let f = Fixture(reduced: false, now: { time })
            XCTAssertTrue(f.present(full: full))
            for i in 0..<10 {
                let old = try XCTUnwrap(f.engine.current)
                time += 0.05
                if i.isMultiple(of: 2) { f.engine.close() } else { f.engine.reopen() }
                let new = try XCTUnwrap(f.engine.current)
                XCTAssertEqual(new.target, 1 - old.target)
                XCTAssertEqual(new.from, old.value(at: 0.05), accuracy: 0.0001)
                XCTAssertEqual(new.initialVelocity, old.velocity(at: 0.05), accuracy: 0.0001)
            }
            f.engine.reset()
            f.checkRestored()
        }
    }

    @MainActor
    func testTouchShieldCatchDragAndReopen() throws {
        for full in [false, true] {
            var time = CACurrentMediaTime()
            let f = Fixture(reduced: false, now: { time })
            XCTAssertTrue(f.present(full: full))
            let point = CGPoint(x: 75, y: 190)
            XCTAssertTrue(f.container.hitTest(point, with: nil) is ExpansionInput)
            let curve = try XCTUnwrap(f.engine.current)
            time += 0.12
            XCTAssertTrue(f.engine.beginDrag(at: point))
            XCTAssertFalse(f.engine.beginDrag(at: point))
            XCTAssertNil(f.engine.current)
            let p = f.engine.progress
            XCTAssertEqual(p, curve.value(at: 0.12), accuracy: 0.0001)
            let card = try XCTUnwrap(f.destination.superview?.superview)
            XCTAssertNil(card.layer.animationKeys()?.first { $0.hasPrefix("playground.expansion.") })
            f.engine.drag(by: 39)
            XCTAssertEqual(f.engine.progress, p - 0.1, accuracy: 0.0001)
            f.engine.endDrag(velocity: 780)
            let closing = try XCTUnwrap(f.engine.current)
            XCTAssertEqual(closing.initialVelocity, -2, accuracy: 0.0001)
            XCTAssertEqual(closing.from, f.engine.progress)
            XCTAssertEqual(closing.target, 0)
            time += 0.08
            XCTAssertFalse(f.engine.beginDrag(at: CGPoint(x: 6, y: 10)))
            XCTAssertTrue(f.engine.beginDrag(at: point))
            f.engine.endDrag(velocity: 0, tap: true)
            let opened = try XCTUnwrap(f.engine.current)
            XCTAssertEqual(opened.target, 1)
            XCTAssertEqual(opened.initialVelocity, closing.velocity(at: 0.08), accuracy: 0.0001)
            f.engine.reset()
            f.checkRestored()
        }
    }

    @MainActor
    func testCancelledDragIgnoresInterruptedCompletion() {
        var time = CACurrentMediaTime()
        let f = Fixture(reduced: false, now: { time })
        XCTAssertTrue(f.present())
        time += 0.1
        let point = CGPoint(x: 75, y: 190)
        XCTAssertTrue(f.engine.beginDrag(at: point))
        f.engine.drag(by: 50)
        let held = expectation(description: "held past old completion")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { held.fulfill() }
        wait(for: [held], timeout: 3)
        XCTAssertEqual(f.engine.phase, .dragging)
        let open = expectation(description: "restore detail")
        f.engine.didChange = { if $0 == .open { open.fulfill() } }
        time = CACurrentMediaTime()
        f.engine.endDrag(velocity: 800, cancelled: true)
        wait(for: [open], timeout: 5)
        XCTAssertFalse(f.container.hitTest(point, with: nil) is ExpansionInput)
        XCTAssertTrue(f.engine.beginDrag(at: point))
        f.engine.drag(by: 160)
        f.engine.endDrag(velocity: 0)
        XCTAssertEqual(f.engine.phase, .closing)
        f.engine.reset()
        f.checkRestored()
    }

    @MainActor
    func testRepeatedOpenCloseAndRealTargetCoordinates() {
        let f = Fixture(reduced: true)
        for i in 0..<20 {
            let full = i.isMultiple(of: 2)
            XCTAssertTrue(f.present(full: full))
            XCTAssertFalse(f.present())
            XCTAssertEqual(f.engine.phase, .open)
            let measured = f.destination.convert(f.destination.bounds, to: f.container)
            XCTAssertEqual(measured, full ? f.container.bounds : f.target)
            f.engine.close()
            f.checkRestored()
        }
    }

    @MainActor
    func testCancelOpeningRestoresSourceAndIgnoresStaleCompletion() {
        var time = CACurrentMediaTime()
        let f = Fixture(reduced: false, now: { time })
        let done = expectation(description: "returned to source")
        f.engine.didChange = { phase in
            if phase == .idle { done.fulfill() }
        }
        XCTAssertTrue(f.present())
        XCTAssertEqual(f.engine.phase, .opening)
        time += 0.1
        f.engine.cancel()
        XCTAssertEqual(f.engine.phase, .cancelling)
        f.engine.cancel()
        wait(for: [done], timeout: 5)
        f.checkRestored()
    }

    @MainActor
    func testCancelClosingReturnsToDetailThenCloseAgain() {
        var time = CACurrentMediaTime()
        let f = Fixture(reduced: false, now: { time })
        let opened = expectation(description: "open")
        let restored = expectation(description: "cancel close")
        let closed = expectation(description: "close once")
        f.engine.didChange = { if $0 == .open { opened.fulfill() } }
        XCTAssertTrue(f.present())
        wait(for: [opened], timeout: 5)
        f.engine.didChange = { if $0 == .open { restored.fulfill() } }
        time = CACurrentMediaTime()
        f.engine.close()
        XCTAssertEqual(f.engine.phase, .closing)
        time += 0.08
        f.engine.cancel()
        XCTAssertEqual(f.engine.phase, .cancelling)
        wait(for: [restored], timeout: 5)
        XCTAssertEqual(f.engine.phase, .open)
        XCTAssertTrue(f.destination.isDescendant(of: f.container))
        f.engine.didChange = { if $0 == .idle { closed.fulfill() } }
        time = CACurrentMediaTime()
        f.engine.close()
        wait(for: [closed], timeout: 5)
        f.checkRestored()
    }

    @MainActor
    func testContainerResetAndRejectedPresentation() {
        let f = Fixture(reduced: false)
        XCTAssertFalse(f.engine.present(in: f.container, source: f.source,
                                        destination: f.destination, target: .zero, radius: 22))
        f.checkRestored()
        XCTAssertTrue(f.present())
        f.engine.reset()
        f.engine.reset()
        f.checkRestored()
        XCTAssertTrue(f.present(full: true))
        f.engine.reset()
        f.checkRestored()
    }
}
