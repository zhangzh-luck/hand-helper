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
