import XCTest
import UIKit
@testable import ExpansionPlayground

final class ExpansionGeometryTests: XCTestCase {
    private let start = CGRect(x: 76, y: 360, width: 48, height: 112)

    func testFullScreenAndOffCenterTargets() throws {
        for target in [CGRect(x: 0, y: 0, width: 393, height: 852),
                       CGRect(x: 93, y: 120, width: 420, height: 520)] {
            let geometry = try XCTUnwrap(ExpansionGeometry(origin: start, destination: target,
                                                         sourceRadius: 8, targetRadius: 22))
            let motion = ExpansionChoreography(geometry: geometry)
            let first = motion.frame(.init(time: 0, isOpening: true))
            let mid = motion.frame(.init(time: 0.5, isOpening: true))
            let last = motion.frame(.init(time: 1, isOpening: true))
            XCTAssertEqual(first.card, start)
            XCTAssertEqual(first.radius, 8)
            XCTAssertEqual(mid.card.minX, start.minX + 0.7 * (target.minX - start.minX), accuracy: 0.00001)
            XCTAssertEqual(mid.card.minY, start.minY + 0.7 * (target.minY - start.minY), accuracy: 0.00001)
            XCTAssertEqual(mid.card.maxY, (target.maxY + start.maxY) / 2, accuracy: 0.00001)
            XCTAssertEqual(mid.radius, 15)
            XCTAssertEqual(last.card, target)
            XCTAssertEqual(last.radius, 22)
            XCTAssertEqual(last.originContent, 0)
            XCTAssertEqual(last.flightAlpha, 1)
            for i in 0...120 {
                let t = CGFloat(i) / 120
                let forward = motion.frame(.init(time: t, isOpening: true))
                let back = motion.frame(.init(time: t, isOpening: false))
                XCTAssertEqual(forward.card, back.card)
                XCTAssertEqual(forward.radius, back.radius)
                XCTAssertEqual(forward.radius, 8 + t * 14, accuracy: 0.00001)
            }
        }
    }

    func testExtremeDownwardTravelAndInvalidInput() throws {
        let rect = CGRect(x: -20, y: 0, width: 90, height: 40)
        let target = CGRect(x: 350, y: 400, width: 60, height: 80)
        let geometry = try XCTUnwrap(ExpansionGeometry(origin: rect, destination: target,
                                                     sourceRadius: 200, targetRadius: 200))
        XCTAssertEqual(geometry.sourceRadius, 20)
        XCTAssertEqual(geometry.targetRadius, 30)
        for i in 0...480 {
            let frame = ExpansionChoreography(geometry: geometry).frame(.init(time: CGFloat(i) / 480, isOpening: true))
            XCTAssertGreaterThan(frame.card.size.height, 0)
            XCTAssertGreaterThan(frame.card.size.width, 0)
            XCTAssertLessThanOrEqual(frame.radius * 2, min(frame.card.width, frame.card.height))
        }
        for bad in [CGRect.null, .infinite, .zero, CGRect(x: 0, y: 1, width: -1, height: 2)] {
            XCTAssertNil(ExpansionGeometry(origin: rect, destination: bad, sourceRadius: 0, targetRadius: 0))
            XCTAssertNil(ExpansionGeometry(origin: bad, destination: rect, sourceRadius: 0, targetRadius: 0))
        }
    }

    func testSpringSamplingAndReversalContinuity() {
        let rest = NavigationSpringRest(value: 0.0005, velocity: 0.01)
        let open = NavigationSpringCurve(from: 0, target: 1, spring: .init(duration: 0.38, bounce: 0), rest: rest)
        let t = 0.08
        let back = NavigationSpringCurve(from: open.value(at: t), velocity: open.velocity(at: t),
                                         target: 0, spring: .init(duration: 0.32, bounce: 0), rest: rest)
        XCTAssertEqual(back.value(at: 0), open.value(at: t), accuracy: 1e-8)
        XCTAssertEqual(back.velocity(at: 0), open.velocity(at: t), accuracy: 1e-8)
        let samples = NavigationKeyframeTiming(origin: .atCommit, duration: back.restTime, factor: 1).sampleTimes
        XCTAssertEqual(samples.first, 0)
        XCTAssertEqual(samples.last, back.restTime)
        XCTAssertEqual(back.value(at: back.restTime), 0)
        XCTAssertEqual(back.velocity(at: back.restTime), 0)
    }
}
