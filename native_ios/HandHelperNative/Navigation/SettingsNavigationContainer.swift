import UIKit

/// A page may supply a separate transition participant, such as a future navigation bar.
/// The container owns its lifetime for exactly one transition.
@MainActor
protocol SettingsNavigationTransitionParticipant: AnyObject {
    func navigationTransitionWillBegin(in container: UIView, from: UIViewController,
                                       to: UIViewController, isPush: Bool)
    func navigationTransitionDidUpdate(progress: CGFloat, isPush: Bool)
    func navigationTransitionDidEnd(completed: Bool)
}

/// Owns a persistent root controller and the application's outer settings stack.
@MainActor
final class SettingsNavigationContainer: UIViewController, UIGestureRecognizerDelegate {
    let rootController: UIViewController
    weak var transitionParticipant: (any SettingsNavigationTransitionParticipant)?
    private let navigationBarTransition = SettingsNavigationBarTransition()

    private struct Entry {
        let id: UUID
        let controller: UIViewController
    }
    private var entries: [Entry]
    private(set) var transitionState: SettingsTransitionState
    private let dimView = UIView()
    private var activeID: UUID?
    private var displayLink: CADisplayLink?
    private var spring = SettingsNavigationSpring(value: 0, target: 0)
    private var lastFrameTime: CFTimeInterval?
    private var containerAppeared = false
    private var isInteractive = false
    private var transitionAnimated = true
    private var transitionAppearanceStarted = false
    private var authenticationRevision: Int?

    var viewControllers: [UIViewController] { entries.map(\.controller) }

    func synchronizeAuthentication(revision: Int) {
        defer { authenticationRevision = revision }
        guard let previous = authenticationRevision, previous != revision else { return }
        if let active = transitionState.transition {
            render(progress: 0, isPush: active.direction == .push)
            finish(id: active.id, completed: false)
        }
        while entries.count > 1 {
            guard pop(animated: false) else { break }
        }
    }

    init(rootController: UIViewController) {
        self.rootController = rootController
        let id = UUID()
        entries = [Entry(id: id, controller: rootController)]
        transitionState = SettingsTransitionState(root: id)
        super.init(nibName: nil, bundle: nil)
        addChild(rootController)
    }

    required init?(coder: NSCoder) { fatalError("Use init(rootController:)") }

    override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
    override var childForStatusBarStyle: UIViewController? { entries.last?.controller }
    override var childForStatusBarHidden: UIViewController? { entries.last?.controller }
    override var childForHomeIndicatorAutoHidden: UIViewController? { entries.last?.controller }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        entries.last?.controller.supportedInterfaceOrientations ?? .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationBarTransition.hostController = self
        install(entries[0].controller)
        rootController.didMove(toParent: self)
        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
        edge.edges = .left
        edge.delegate = self
        view.addGestureRecognizer(edge)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        entries.last?.controller.beginAppearanceTransition(true, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        entries.last?.controller.endAppearanceTransition()
        containerAppeared = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let active = transitionState.transition {
            let complete = active.progress >= 0.5
            render(progress: complete ? 1 : 0, isPush: active.direction == .push)
            finish(id: active.id, completed: complete)
        }
        containerAppeared = false
        entries.last?.controller.beginAppearanceTransition(false, animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        entries.last?.controller.endAppearanceTransition()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let active = transitionState.transition {
            render(progress: active.progress, isPush: active.direction == .push)
        } else {
            entries.last?.controller.view.frame = view.bounds
        }
    }

    @discardableResult
    func push(_ controller: UIViewController, animated: Bool = true) -> Bool {
        loadViewIfNeeded()
        guard controller.parent == nil, !viewControllers.contains(where: { $0 === controller }) else { return false }
        let entry = Entry(id: UUID(), controller: controller)
        guard let id = transitionState.beginPush(entry.id) else { return false }
        entries.append(entry)
        addChild(controller)
        install(controller)
        controller.didMove(toParent: self)
        begin(id: id, isPush: true, interactive: false, animated: animated)
        animate(to: 1, id: id, velocity: 0, animated: animated)
        return true
    }

    @discardableResult
    func pop(animated: Bool = true) -> Bool {
        loadViewIfNeeded()
        guard let id = transitionState.beginPop(interactive: false) else { return false }
        begin(id: id, isPush: false, interactive: false, animated: animated)
        animate(to: 1, id: id, velocity: 0, animated: animated)
        return true
    }

    private func install(_ controller: UIViewController) {
        controller.loadViewIfNeeded()
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controller.view)
    }

    private func begin(id: UUID, isPush: Bool, interactive: Bool, animated: Bool) {
        guard entries.count > 1 else { return }
        activeID = id
        isInteractive = interactive
        spring = SettingsNavigationSpring(value: 0, target: 0)
        transitionAnimated = animated && !UIAccessibility.isReduceMotionEnabled
        let lower = entries[entries.count - 2].controller
        let upper = entries[entries.count - 1].controller
        if lower.view.superview == nil { install(lower) }
        if upper.view.superview == nil { install(upper) }
        view.bringSubviewToFront(lower.view)
        dimView.backgroundColor = .black
        dimView.isUserInteractionEnabled = false
        view.addSubview(dimView)
        view.bringSubviewToFront(upper.view)
        navigationBarTransition.navigationTransitionWillBegin(in: view, from: isPush ? lower : upper,
                                                               to: isPush ? upper : lower, isPush: isPush)
        if containerAppeared {
            (isPush ? lower : upper).beginAppearanceTransition(false, animated: transitionAnimated)
            (isPush ? upper : lower).beginAppearanceTransition(true, animated: transitionAnimated)
            transitionAppearanceStarted = true
        }
        transitionParticipant?.navigationTransitionWillBegin(in: view, from: isPush ? lower : upper,
                                                              to: isPush ? upper : lower, isPush: isPush)
        render(progress: 0, isPush: isPush)
    }

    private func render(progress: CGFloat, isPush: Bool) {
        guard entries.count > 1 else { return }
        let p = min(1, max(0, progress))
        let fraction = isPush ? p : 1 - p
        let bounds = view.bounds
        let lower = entries[entries.count - 2].controller.view!
        let upper = entries[entries.count - 1].controller.view!
        lower.frame = bounds.offsetBy(dx: -bounds.width * 0.3 * fraction, dy: 0)
        upper.frame = bounds.offsetBy(dx: bounds.width * (1 - fraction), dy: 0)
        dimView.frame = bounds
        dimView.alpha = 0.1 * fraction
        navigationBarTransition.navigationTransitionDidUpdate(progress: p, isPush: isPush)
        transitionParticipant?.navigationTransitionDidUpdate(progress: p, isPush: isPush)
    }

    private func animate(to target: CGFloat, id: UUID, velocity: CGFloat, animated: Bool) {
        guard let active = transitionState.transition, active.id == id else { return }
        let reduce = UIAccessibility.isReduceMotionEnabled
        guard animated && !reduce && view.window != nil else {
            render(progress: target, isPush: active.direction == .push)
            finish(id: id, completed: target == 1)
            return
        }
        spring.target = target
        spring.parameters = active.interactive ? SettingsNavigationSpring.release : SettingsNavigationSpring.regular
        if active.interactive, velocity.isFinite { spring.velocity = velocity / max(view.bounds.width, 1) }
        startDisplayLinkIfNeeded()
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        lastFrameTime = nil
        let link = CADisplayLink(target: self, selector: #selector(advanceAnimation(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func advanceAnimation(_ link: CADisplayLink) {
        guard let id = activeID, let active = transitionState.transition, active.id == id else {
            link.invalidate()
            displayLink = nil
            return
        }
        let dt = min(0.05, max(0, link.timestamp - (lastFrameTime ?? link.timestamp)))
        lastFrameTime = link.timestamp
        spring.advance(CGFloat(dt))
        transitionState.updateProgress(id: id, progress: spring.value)
        render(progress: spring.value, isPush: active.direction == .push)
        if spring.settled {
            if isInteractive {
                link.invalidate(); displayLink = nil; lastFrameTime = nil
            } else {
                render(progress: spring.target, isPush: active.direction == .push)
                finish(id: id, completed: spring.target == 1)
            }
        }
    }

    private func finish(id: UUID, completed: Bool) {
        guard let active = transitionState.transition, active.id == id, activeID == id else { return }
        let isPush = active.direction == .push
        let lower = entries[entries.count - 2].controller
        let upper = entries[entries.count - 1].controller
        if transitionAppearanceStarted {
            if !completed {
                (isPush ? lower : upper).beginAppearanceTransition(true, animated: false)
                (isPush ? upper : lower).beginAppearanceTransition(false, animated: false)
            }
            lower.endAppearanceTransition()
            upper.endAppearanceTransition()
            transitionAppearanceStarted = false
        }
        navigationBarTransition.navigationTransitionDidEnd(completed: completed)
        _ = transitionState.finish(id: id, completed: completed)
        if (isPush && !completed) || (!isPush && completed) {
            upper.willMove(toParent: nil)
            upper.view.removeFromSuperview()
            upper.removeFromParent()
            entries.removeLast()
        }
        let visible = entries.last!.controller
        for entry in entries where entry.controller !== visible { entry.controller.view.removeFromSuperview() }
        visible.view.frame = view.bounds
        dimView.removeFromSuperview()
        displayLink?.invalidate()
        displayLink = nil
        activeID = nil
        isInteractive = false
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        transitionParticipant?.navigationTransitionDidEnd(completed: completed)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: view)
        return entries.count > 1 && activeID == nil && velocity.x > 0 && abs(velocity.x) > abs(velocity.y)
    }

    @objc private func handleEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        switch pan.state {
        case .began:
            _ = beginInteractivePop()
        case .changed:
            updateInteractivePop(translation: pan.translation(in: view).x)
        case .ended, .cancelled, .failed:
            endInteractivePop(velocity: pan.velocity(in: view).x, cancelled: pan.state != .ended)
        default: break
        }
    }

    @discardableResult
    func beginInteractivePop() -> Bool {
        loadViewIfNeeded()
        guard let id = transitionState.beginPop(interactive: true) else { return false }
        begin(id: id, isPush: false, interactive: true, animated: true)
        return true
    }

    func updateInteractivePop(translation: CGFloat) {
        guard let id = activeID, isInteractive else { return }
        transitionState.updateInteractive(id: id, translation: translation, width: view.bounds.width)
        spring.target = transitionState.transition?.progress ?? 0
        spring.parameters = SettingsNavigationSpring.tracking
        if UIAccessibility.isReduceMotionEnabled || view.window == nil {
            spring.value = spring.target
            render(progress: spring.value, isPush: false)
        } else { startDisplayLinkIfNeeded() }
    }

    func endInteractivePop(velocity: CGFloat, cancelled: Bool, animated: Bool = true) {
        guard let id = activeID, isInteractive else { return }
        transitionState.updateProgress(id: id, progress: spring.value)
        let complete = transitionState.shouldCompleteInteractive(id: id, velocity: velocity,
                                                                   width: view.bounds.width, cancelled: cancelled) ?? false
        isInteractive = false
        animate(to: complete ? 1 : 0, id: id, velocity: velocity, animated: animated)
    }
}
