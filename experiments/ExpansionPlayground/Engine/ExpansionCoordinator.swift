// Adapted from Telegram-iOS NavigationTransitionCoordinator and QrStudioExpansionDestination.
// 4334a025cfdfcbf10ed5d98d5f07914797e7c19f, GPL-2.0-or-later.
import UIKit

@MainActor
final class ExpansionCoordinator {
    enum Phase { case idle, opening, open, closing, cancelling }
    private(set) var phase: Phase = .idle
    var didChange: ((Phase) -> Void)?
    private var renderer: ExpansionRenderer?
    private var current: NavigationSpringCurve?
    private var started: CFTimeInterval = 0
    private var generation = 0
    private var opening = true
    private let now: () -> CFTimeInterval
    private let reduceMotion: () -> Bool
    private let factor: Double

    init(slowMotion: Bool = false, now: @escaping () -> CFTimeInterval = { CACurrentMediaTime() },
         reduceMotion: @escaping () -> Bool = { UIAccessibility.isReduceMotionEnabled }) {
        self.factor = slowMotion ? 4 : 1
        self.now = now
        self.reduceMotion = reduceMotion
    }

    @discardableResult
    func present(in container: UIView, source: UIView, destination: UIView, target: CGRect,
                 radius: CGFloat, surface: UIColor = .systemBackground) -> Bool {
        guard phase == .idle, !container.bounds.isEmpty,
              let renderer = ExpansionRenderer(container: container, source: source, destination: destination,
                                               target: target, targetRadius: radius, surface: surface)
        else { return false }
        self.renderer = renderer
        renderer.scrim.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        opening = true
        run(from: 0, velocity: 0, to: 1, phase: .opening)
        return true
    }

    func close() {
        guard phase == .open else { return }
        opening = false
        run(from: 1, velocity: 0, to: 0, phase: .closing)
    }

    func cancel() {
        guard phase == .opening || phase == .closing, let current else { return }
        let time = max(0, now() - started) / factor
        // Retain the original opacity windows so reversal has no discontinuity.
        run(from: current.value(at: time), velocity: current.velocity(at: time),
            to: opening ? 0 : 1, phase: .cancelling)
    }

    // Containers call this before disappearing or changing coordinate systems.
    func reset() {
        guard renderer != nil else { return }
        generation += 1
        current = nil
        renderer?.restore()
        renderer = nil
        phase = .idle
        didChange?(phase)
    }

    private func run(from: CGFloat, velocity: CGFloat, to target: CGFloat, phase: Phase) {
        guard let renderer else { return }
        generation += 1
        let token = generation
        self.phase = phase
        let spring = NavigationTransitionSpring(duration: target == 1 ? 0.38 : 0.32, bounce: 0)
        let curve = NavigationSpringCurve(from: from, velocity: velocity, target: target,
            spring: spring, rest: NavigationSpringRest(value: 0.0005, velocity: 0.01))
        current = curve
        let motion = ExpansionChoreography(geometry: renderer.geometry)
        let animated = !reduceMotion() && curve.restTime > 0
        let timing = NavigationKeyframeTiming(origin: .atCommit,
            duration: animated ? curve.restTime : 0, factor: factor)
        let frames = timing.sampleTimes.map { t in
            motion.frame(ExpansionClock(time: animated ? curve.value(at: t) : target, isOpening: opening))
        }
        // Keep the stage hit-testable so taps cannot reach the playground below.
        renderer.allowsDetailInteraction = false
        started = now()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated {
            CATransaction.setCompletionBlock { [weak self] in
                DispatchQueue.main.async { self?.complete(token) }
            }
        }
        renderer.render(frames, timing: animated ? timing.withOrigin(.explicit(started)) : nil, owner: token)
        CATransaction.commit()
        didChange?(phase)
        if !animated { complete(token) }
    }

    private func complete(_ token: Int) {
        guard token == generation, let current, let renderer else { return }
        if current.target == 0 {
            reset()
        } else {
            self.current = nil
            renderer.allowsDetailInteraction = true
            phase = .open
            didChange?(phase)
        }
    }
}
