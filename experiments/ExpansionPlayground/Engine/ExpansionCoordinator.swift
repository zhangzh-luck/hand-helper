// Adapted from Telegram-iOS NavigationTransitionCoordinator and QrStudioExpansionDestination.
// 4334a025cfdfcbf10ed5d98d5f07914797e7c19f, GPL-2.0-or-later.
import UIKit

@MainActor
final class ExpansionCoordinator {
    enum Phase { case idle, opening, open, closing, cancelling, dragging }
    private(set) var phase: Phase = .idle
    var didChange: ((Phase) -> Void)?
    private var renderer: ExpansionRenderer?
    private(set) var current: NavigationSpringCurve?
    private struct Catch {
        let progress: CGFloat
        let velocity: CGFloat
        let target: CGFloat
    }
    private var caught: Catch?
    private(set) var progress: CGFloat = 0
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
        renderer.input.attach(to: self)
        renderer.scrim.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        opening = true
        run(from: 0, velocity: 0, to: 1, phase: .opening)
        return true
    }

    func close() {
        redirect(to: 0, phase: .closing)
    }

    func reopen() {
        redirect(to: 1, phase: .opening)
    }

    func cancel() {
        guard phase == .opening || phase == .closing, let current else { return }
        redirect(to: 1 - current.target, phase: .cancelling)
    }

    // Adapted from NavigationTransitionCoordinator.catchExpansionBySwipe.
    // Keep the same opacity windows until we reach a settled endpoint.
    private func sample() -> Catch? {
        guard let renderer else { return nil }
        if phase == .open { return Catch(progress: 1, velocity: 0, target: 1) }
        guard let current else { return nil }
        let t = max(0, now() - started) / factor
        let value = renderer.visibleProgress(fallback: current.value(at: t))
        return Catch(progress: min(1, max(0, value)), velocity: current.velocity(at: t), target: current.target)
    }

    private func redirect(to target: CGFloat, phase: Phase) {
        guard let pose = sample(), pose.target != target else { return }
        if self.phase == .open { opening = false }
        if current != nil && !reduceMotion() { renderer?.capture() }
        run(from: pose.progress, velocity: pose.velocity, to: target, phase: phase)
    }

    func beginDrag(at point: CGPoint) -> Bool {
        guard let renderer, let pose = sample(),
              pose.target == 1 || renderer.canReopen(at: point) else { return false }
        if phase == .open { opening = false }
        generation += 1
        if current != nil { renderer.capture() }
        current = nil
        caught = pose
        renderer.input.isHidden = false
        phase = .dragging
        draw(pose.progress)
        didChange?(phase)
        return true
    }

    private func draw(_ value: CGFloat) {
        guard let renderer else { return }
        progress = value
        let frame = ExpansionChoreography(geometry: renderer.geometry)
            .frame(ExpansionClock(time: value, isOpening: opening))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.render([frame], timing: nil, owner: generation, interactive: true)
        CATransaction.commit()
    }

    func drag(by dy: CGFloat) {
        guard let caught, let renderer else { return }
        let next = min(1, max(0, caught.progress - dy / renderer.stage.bounds.width))
        if progress != next { draw(next) }
    }

    // NavigationExpansion.swift navigationExpansionCommits, mapped to vertical travel.
    private func commits(_ distance: CGFloat, _ speed: CGFloat, _ width: CGFloat) -> Bool {
        let projected = distance + speed * 0.998 / (1.0 - 0.998) / 1000.0
        return distance > width * 0.3 || (projected > width * 0.5 && speed > 300)
    }

    func endDrag(velocity: CGFloat, tap: Bool = false, cancelled: Bool = false) {
        guard let caught, let renderer else { return }
        self.caught = nil
        let width = renderer.stage.bounds.width
        let target: CGFloat
        if cancelled { target = caught.target }
        else if tap { target = 1 - caught.target }
        else if velocity < -300 && commits(progress * width, -velocity, width) { target = 1 }
        else if velocity > 300 && commits((1 - progress) * width, velocity, width) { target = 0 }
        else if caught.target == 1 { target = commits((1 - progress) * width, velocity, width) ? 0 : 1 }
        else { target = commits(progress * width, -velocity, width) ? 1 : 0 }
        let speed = tap ? caught.velocity : (cancelled ? 0 : -velocity / width * factor)
        run(from: progress, velocity: speed, to: target, phase: target == 1 ? .opening : .closing)
    }

    // Containers call this before disappearing or changing coordinate systems.
    func reset() {
        guard renderer != nil else { return }
        generation += 1
        current = nil
        caught = nil
        progress = 0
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
        renderer.input.isHidden = false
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
            progress = 1
            renderer.input.isHidden = true
            phase = .open
            didChange?(phase)
        }
    }
}
