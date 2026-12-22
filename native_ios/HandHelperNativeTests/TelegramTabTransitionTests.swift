import UIKit
import XCTest
@testable import HandHelperNative

@MainActor
private final class TabExitProbe: UIView {
    var businessAnimationAtExit: CAAnimation?

    override func willMove(toSuperview newSuperview: UIView?) {
        // UIKit can discard animations as soon as a view leaves its window.
        if newSuperview == nil {
            businessAnimationAtExit = layer.animation(forKey: "business")
        }
        super.willMove(toSuperview: newSuperview)
    }
}

@MainActor
private final class TabContext: NSObject, UIViewControllerContextTransitioning {
    let containerView: UIView
    let from: UIViewController
    let to: UIViewController
    var transitionWasCancelled = false
    let isAnimated = true
    let isInteractive = false
    let presentationStyle: UIModalPresentationStyle = .none
    let targetTransform = CGAffineTransform.identity
    var results: [Bool] = []
    var onComplete: (() -> Void)?

    init(_ from: UIViewController, _ to: UIViewController, container: UIView) {
        self.from = from
        self.to = to
        containerView = container
        super.init()
        from.view.frame = container.bounds
        container.addSubview(from.view)
    }

    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? {
        key == .from ? from : to
    }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { key == .from ? from.view : to.view }
    func initialFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
    func finalFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
    func completeTransition(_ didComplete: Bool) {
        results.append(didComplete)
        onComplete?()
    }
    func updateInteractiveTransition(_ percentComplete: CGFloat) {}
    func finishInteractiveTransition() {}
    func cancelInteractiveTransition() { transitionWasCancelled = true }
    func pauseInteractiveTransition() {}
}

final class TelegramTabTransitionTests: XCTestCase {
    @MainActor
    func testEveryPairAndFallbacks() {
        let roots = AppTab.allCases.map { _ in UIViewController() }
        let tabs = UITabBarController()
        tabs.viewControllers = roots
        XCTAssertEqual(roots.count, 4)
        for from in roots {
            for (index, to) in roots.enumerated() {
                XCTAssertEqual(TelegramTabTransition.canAnimate(from: from, to: to, roots: roots,
                    width: .compact, reduceMotion: false), from !== to)
                XCTAssertFalse(TelegramTabTransition.canAnimate(from: from, to: to, roots: roots,
                    width: .regular, reduceMotion: false))
                XCTAssertFalse(TelegramTabTransition.canAnimate(from: from, to: to, roots: roots,
                    width: .compact, reduceMotion: true))
                guard from !== to else { continue }
                tabs.selectedIndex = index
                let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
                let context = TabContext(from, to, container: container)
                let animator = TelegramTabTransition(tabs: tabs)
                animator.animateTransition(using: context)
                animator.finishBeforeNextSelection()
                XCTAssertEqual(context.results, [true])
                XCTAssertTrue(container.subviews.last === to.view)
                XCTAssertNil(from.view.superview)
            }
        }
        XCTAssertFalse(TelegramTabTransition.canAnimate(from: roots[0], to: UIViewController(),
            roots: roots, width: .compact, reduceMotion: false))
        for height: CGFloat in [0, -1, 3, .nan, .infinity] {
            XCTAssertEqual(TelegramTabTransition.scale(height: height), 0.998)
        }
    }

    @MainActor
    func testNaturalFadeCommitsOnce() {
        let tabs = UITabBarController()
        let a = UIViewController(), b = UIViewController()
        tabs.viewControllers = [a, b]
        tabs.selectedIndex = 1
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let context = TabContext(a, b, container: container)
        let animator = TelegramTabTransition(tabs: tabs)
        let done = expectation(description: "fade committed")
        context.onComplete = { done.fulfill() }
        animator.animateTransition(using: context)
        wait(for: [done], timeout: 5)
        animator.animationEnded(true)
        XCTAssertEqual(context.results, [true])
        XCTAssertNil(a.view.superview)
        XCTAssertTrue(b.view.superview === container)
    }

    @MainActor
    func testFadeParametersAndPreservationOfUnrelatedAnimations() throws {
        let tabs = UITabBarController()
        let a = UIViewController(), b = UIViewController()
        let probe = TabExitProbe()
        a.view = probe
        tabs.viewControllers = [a, b]
        tabs.selectedIndex = 1
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let context = TabContext(a, b, container: container)
        let animator = TelegramTabTransition(tabs: tabs)
        let unrelated = CABasicAnimation(keyPath: "cornerRadius")
        unrelated.fromValue = 0
        unrelated.toValue = 16
        unrelated.duration = 10
        a.view.layer.add(unrelated, forKey: "business")
        b.view.layer.allowsGroupOpacity = false
        animator.animateTransition(using: context)
        b.view.layer.add(unrelated, forKey: "business")
        let scale = try XCTUnwrap(b.view.layer.animation(forKey: "HandHelper.tab.scale") as? CABasicAnimation)
        XCTAssertEqual(try XCTUnwrap(scale.fromValue as? NSNumber).doubleValue, 849.0 / 852.0, accuracy: 0.000001)
        XCTAssertEqual(scale.duration, 0.15)
        XCTAssertEqual(scale.fillMode, .both)
        XCTAssertEqual(a.view.layer.animation(forKey: "HandHelper.tab.scale")?.duration, 0.12)
        XCTAssertNil(a.view.layer.animation(forKey: "HandHelper.tab.fade"))
        XCTAssertEqual(b.view.layer.animation(forKey: "HandHelper.tab.fade")?.duration, 0.10)
        // Exercise cleanup in the same transaction, before Core Animation can
        // discard the animations of the test's detached view tree.
        animator.animationEnded(true)
        XCTAssertEqual(context.results, [true])
        XCTAssertNil(a.view.superview)
        XCTAssertTrue(b.view.superview === container)
        XCTAssertFalse(b.view.layer.allowsGroupOpacity)
        XCTAssertNotNil(probe.businessAnimationAtExit)
        XCTAssertNotNil(b.view.layer.animation(forKey: "business"))
        XCTAssertEqual(b.view.alpha, 1)
        XCTAssertEqual(b.view.transform, .identity)
    }

    @MainActor
    func testRapidForwardAndReverseSelectionIgnoreLateCompletion() {
        for next in [0, 2] {
            let tabs = UITabBarController()
            let roots = AppTab.allCases.map { _ in UIViewController() }
            tabs.viewControllers = roots
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            tabs.selectedIndex = 1
            let first = TelegramTabTransition(tabs: tabs)
            let ab = TabContext(roots[0], roots[1], container: container)
            first.animateTransition(using: ab)
            first.finishBeforeNextSelection()
            tabs.selectedIndex = next
            let second = TelegramTabTransition(tabs: tabs)
            let bc = TabContext(roots[1], roots[next], container: container)
            second.animateTransition(using: bc)
            first.animationEnded(true)
            first.finishBeforeNextSelection()
            XCTAssertTrue(container.subviews.last === roots[next].view)
            XCTAssertNotNil(roots[next].view.layer.animation(forKey: "HandHelper.tab.fade"))
            second.finishBeforeNextSelection()
            XCTAssertEqual(ab.results, [true])
            XCTAssertEqual(bc.results, [true])
            XCTAssertEqual(container.subviews.count, 1)
            for root in roots where root.isViewLoaded {
                XCTAssertEqual(root.view.alpha, 1)
                XCTAssertEqual(root.view.transform, .identity)
                XCTAssertNil(root.view.layer.animation(forKey: "HandHelper.tab.scale"))
                XCTAssertNil(root.view.layer.animation(forKey: "HandHelper.tab.fade"))
            }
        }
    }

    @MainActor
    func testCancellationAndReplacedDestination() {
        for replace in [false, true] {
            let tabs = UITabBarController()
            let a = UIViewController(), b = UIViewController()
            tabs.viewControllers = [a, b]
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
            let context = TabContext(a, b, container: container)
            let animator = TelegramTabTransition(tabs: tabs)
            b.view.layer.allowsGroupOpacity = false
            animator.animateTransition(using: context)
            if replace { tabs.viewControllers = [a, UIViewController()] }
            else { context.cancelInteractiveTransition() }
            animator.animationEnded(true)
            animator.animationEnded(false)
            XCTAssertEqual(context.results, [false])
            XCTAssertTrue(a.view.superview === container)
            XCTAssertNil(b.view.superview)
            XCTAssertFalse(b.view.layer.allowsGroupOpacity)
            XCTAssertNil(b.view.layer.animation(forKey: "HandHelper.tab.scale"))
            XCTAssertEqual(b.view.alpha, 1)
            XCTAssertEqual(a.view.transform, .identity)
        }
    }
}
