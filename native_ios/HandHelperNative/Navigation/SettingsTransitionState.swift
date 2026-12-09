import Foundation

/// Stack ownership and interactive transition decisions for the settings container.
/// Rendering and controller containment remain the container's responsibility.
struct SettingsTransitionState {
    enum Direction: Equatable { case push, pop }
    struct Transition: Equatable {
        let id: UUID
        let direction: Direction
        let source: UUID
        let destination: UUID
        var progress: CGFloat
        let interactive: Bool
    }

    private(set) var stack: [UUID]
    private(set) var transition: Transition?

    init(root: UUID) { stack = [root] }

    @discardableResult
    mutating func beginPush(_ destination: UUID) -> UUID? {
        guard transition == nil, let source = stack.last, !stack.contains(destination) else { return nil }
        let id = UUID()
        transition = Transition(id: id, direction: .push, source: source,
                                destination: destination, progress: 0, interactive: false)
        return id
    }

    @discardableResult
    mutating func beginPop(interactive: Bool) -> UUID? {
        guard transition == nil, stack.count > 1 else { return nil }
        let id = UUID()
        transition = Transition(id: id, direction: .pop, source: stack[stack.count - 1],
                                destination: stack[stack.count - 2], progress: 0, interactive: interactive)
        return id
    }

    mutating func updateInteractive(id: UUID, translation: CGFloat, width: CGFloat) {
        guard var active = transition, active.id == id, active.interactive,
              width.isFinite, width > 0, translation.isFinite else { return }
        active.progress = min(1, max(0, translation / width))
        transition = active
    }

    mutating func updateProgress(id: UUID, progress: CGFloat) {
        guard var active = transition, active.id == id, progress.isFinite else { return }
        active.progress = min(1, max(0, progress))
        transition = active
    }

    func shouldCompleteInteractive(id: UUID, velocity: CGFloat, width: CGFloat, cancelled: Bool) -> Bool? {
        guard let active = transition, active.id == id, active.interactive else { return nil }
        guard !cancelled else { return false }
        let projection: CGFloat = width.isFinite && width > 0 && velocity.isFinite ? velocity * 0.2 / width : 0
        return active.progress + projection >= 0.5
    }

    /// Stale completion callbacks never change the active transition or stack.
    @discardableResult
    mutating func finish(id: UUID, completed: Bool) -> Bool {
        guard let active = transition, active.id == id else { return false }
        if completed {
            switch active.direction {
            case .push: stack.append(active.destination)
            case .pop: stack.removeLast()
            }
        }
        transition = nil
        return true
    }
}
