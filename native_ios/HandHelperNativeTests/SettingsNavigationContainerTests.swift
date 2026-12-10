import XCTest
import UIKit
import SwiftUI
@testable import HandHelperNative

@MainActor
final class SettingsNavigationContainerTests: XCTestCase {
    func testNavigationBackgroundCoversWindowTopForDifferentBarPositions() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let bar = SettingsPageNavigationBar(item: SettingsPageNavigationItem(title: "Title"))
        window.addSubview(bar)
        for top in [CGFloat(0), 20, 59, 90] {
            bar.frame = CGRect(x: 0, y: top, width: 390, height: 60)
            bar.layoutIfNeeded()
            let frame = bar.backgroundFrame(in: window)
            XCTAssertEqual(frame.minY, -SettingsNavigationBackground.topExtension, accuracy: 0.001)
            XCTAssertEqual(frame.maxY, top + 60 + SettingsNavigationBackground.bottomExtension, accuracy: 0.001)
        }
    }

    func testRootBackgroundEndsAtRestAvatarAndPreservesWindowCoverage() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let bar = SettingsPageNavigationBar(item: SettingsPageNavigationItem(title: ""))
        window.addSubview(bar)
        bar.frame = CGRect(x: 0, y: 59, width: 390, height: 60)
        bar.updateRootBackdrop(progress: 0, editing: false, offset: 0, active: true)
        let frame = bar.backgroundFrame(in: window)
        XCTAssertEqual(frame.minY, -SettingsNavigationBackground.topExtension, accuracy: 0.001)
        XCTAssertEqual(frame.maxY, bar.frame.minY + SettingsAvatarHeaderLayout.avatarTop(barHeight: bar.bounds.height), accuracy: 0.001)
    }

    func testSettingsAvatarPositionFollowsBarCenter() {
        XCTAssertEqual(SettingsAvatarHeaderLayout.avatarTop(barHeight: 60), 20, accuracy: 0.001)
        XCTAssertEqual(SettingsAvatarHeaderLayout.avatarTop(barHeight: 80), 30, accuracy: 0.001)
        XCTAssertEqual(SettingsAvatarHeaderLayout.avatarSide, 112, accuracy: 0.001)
    }

    func testSharedBackdropCanEndAtScrollViewport() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = SharedTopEdgeHost(frame: CGRect(x: 0, y: 119, width: 390, height: 0))
        window.addSubview(host)
        host.update(active: true, color: .systemBackground, belowAnchor: 0, onAvailability: nil)
        host.layoutIfNeeded()
        let backdrop = host.subviews.first { $0 is SettingsNavigationBackground }
        XCTAssertNotNil(backdrop)
        if let backdrop {
            let frame = backdrop.convert(backdrop.bounds, to: window)
            XCTAssertEqual(frame.minY, -SettingsNavigationBackground.topExtension, accuracy: 0.001)
            XCTAssertEqual(frame.maxY, host.frame.minY, accuracy: 0.001)
        }
    }

    func testNavigationBackgroundFallsBackWhenPrivateBlurDisabled() {
        let oldValue = SettingsNavigationBackground.privateBlurEnabled
        defer { SettingsNavigationBackground.privateBlurEnabled = oldValue }
        SettingsNavigationBackground.privateBlurEnabled = false
        let background = SettingsNavigationBackground(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        background.color = .systemBackground
        background.layoutIfNeeded()
        XCTAssertFalse(background.usingPrivateBlur)
    }

    func testContainmentAndMultilevelNavigation() {
        let root = UIViewController()
        let container = SettingsNavigationContainer(rootController: root)
        container.loadViewIfNeeded()
        let first = UIViewController()
        let second = UIViewController()
        XCTAssertTrue(root.parent === container)
        XCTAssertTrue(container.push(first, animated: false))
        XCTAssertTrue(container.push(second, animated: false))
        XCTAssertEqual(container.viewControllers.count, 3)
        XCTAssertTrue(second.parent === container)
        XCTAssertTrue(container.pop(animated: false))
        XCTAssertNil(second.parent)
        XCTAssertTrue(container.viewControllers.last === first)
        XCTAssertTrue(container.pop(animated: false))
        XCTAssertNil(first.parent)
        XCTAssertTrue(container.viewControllers.last === root)
        XCTAssertFalse(container.pop(animated: false))
    }

    func testRejectsDuplicateOrAlreadyParentedController() {
        let root = UIViewController()
        let container = SettingsNavigationContainer(rootController: root)
        XCTAssertFalse(container.push(root, animated: false))
        let otherParent = UIViewController()
        let child = UIViewController()
        otherParent.addChild(child)
        XCTAssertFalse(container.push(child, animated: false))
        XCTAssertEqual(container.viewControllers.count, 1)
    }

    func testNonAnimatedTransitionNotifiesParticipantAndCommitsState() {
        let container = SettingsNavigationContainer(rootController: UIViewController())
        let participant = RecordingParticipant()
        container.transitionParticipant = participant
        XCTAssertTrue(container.push(UIViewController(), animated: false))
        XCTAssertEqual(participant.progress, [0, 1])
        XCTAssertEqual(participant.results, [true])
        XCTAssertNil(container.transitionState.transition)
        XCTAssertEqual(container.transitionState.stack.count, 2)
    }

    func testInteractiveCancellationPreservesControllerAndState() {
        let root = UIViewController()
        let container = SettingsNavigationContainer(rootController: root)
        container.loadViewIfNeeded()
        container.view.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        let page = UIViewController()
        XCTAssertTrue(container.push(page, animated: false))
        XCTAssertTrue(container.beginInteractivePop())
        container.updateInteractivePop(translation: 200)
        container.endInteractivePop(velocity: 800, cancelled: true, animated: false)
        XCTAssertTrue(container.viewControllers.last === page)
        XCTAssertTrue(page.parent === container)
        XCTAssertEqual(container.transitionState.stack.count, 2)
        XCTAssertNil(container.transitionState.transition)
    }

    func testAppearanceReturnsToSourceAfterCancelledPop() {
        let root = AppearanceController()
        let container = SettingsNavigationContainer(rootController: root)
        container.loadViewIfNeeded()
        container.view.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        container.beginAppearanceTransition(true, animated: false)
        container.endAppearanceTransition()
        let page = AppearanceController()
        XCTAssertTrue(container.push(page, animated: false))
        XCTAssertTrue(container.beginInteractivePop())
        container.updateInteractivePop(translation: 80)
        container.endInteractivePop(velocity: 0, cancelled: true, animated: false)
        XCTAssertEqual(page.events.suffix(2), ["willAppear", "didAppear"])
        XCTAssertEqual(root.events.suffix(2), ["willDisappear", "didDisappear"])
        XCTAssertEqual(page.events.filter { $0 == "didAppear" }.count, 2)
        XCTAssertEqual(root.events.filter { $0 == "didAppear" }.count, 1,
                       "A cancelled pop must not complete an appearance for the covered page")
    }

    func testCompatibleBarsAreReturnedAfterInteractiveCancellation() {
        let root = SettingsNavigationPage(item: SettingsPageNavigationItem(title: "Root")) { Text("Root") }
        let page = SettingsNavigationPage(item: SettingsPageNavigationItem(title: "Child")) { Text("Child") }
        let container = SettingsNavigationContainer(rootController: root)
        container.loadViewIfNeeded()
        container.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        container.view.layoutIfNeeded()
        XCTAssertTrue(container.push(page, animated: false))
        XCTAssertFalse(root.settingsPageNavigationBar.isLoaned)
        XCTAssertFalse(page.settingsPageNavigationBar.isLoaned)
        XCTAssertTrue(container.beginInteractivePop())
        XCTAssertTrue(root.settingsPageNavigationBar.isLoaned)
        XCTAssertTrue(page.settingsPageNavigationBar.isLoaned)
        container.updateInteractivePop(translation: 80)
        container.endInteractivePop(velocity: 0, cancelled: true, animated: false)
        XCTAssertFalse(root.settingsPageNavigationBar.isLoaned)
        XCTAssertFalse(page.settingsPageNavigationBar.isLoaned)
        XCTAssertTrue(page.settingsPageNavigationBar.contentController.view.superview === page.settingsPageNavigationBar)
        XCTAssertTrue(container.beginInteractivePop())
        container.updateInteractivePop(translation: 300)
        container.endInteractivePop(velocity: 0, cancelled: false, animated: false)
        XCTAssertTrue(container.viewControllers.last === root)
        XCTAssertFalse(root.settingsPageNavigationBar.isLoaned)
        XCTAssertFalse(page.settingsPageNavigationBar.isLoaned)
    }

    func testIncompatibleBarsRemainOwnedByTheirPage() {
        let root = UIViewController()
        let page = SettingsNavigationPage(item: SettingsPageNavigationItem(title: "Child")) { Text("Child") }
        let container = SettingsNavigationContainer(rootController: root)
        XCTAssertTrue(container.push(page, animated: false))
        XCTAssertTrue(container.beginInteractivePop())
        XCTAssertFalse(page.settingsPageNavigationBar.isLoaned)
        container.endInteractivePop(velocity: 0, cancelled: true, animated: false)
    }

    func testAuthenticationRevisionClearsMultiplePages() {
        let root = UIViewController()
        let container = SettingsNavigationContainer(rootController: root)
        container.synchronizeAuthentication(revision: 1)
        XCTAssertTrue(container.push(UIViewController(), animated: false))
        XCTAssertTrue(container.push(UIViewController(), animated: false))
        container.synchronizeAuthentication(revision: 2)
        XCTAssertEqual(container.viewControllers.count, 1)
        XCTAssertTrue(container.viewControllers.first === root)
        XCTAssertNil(container.transitionState.transition)
    }

    func testVisibleWindowPushAndInteractivePopRestoreHostingParents() async {
        let root = SettingsNavigationPage(item: SettingsPageNavigationItem(title: "Root")) { Text("Root") }
        let page = SettingsNavigationPage(item: SettingsPageNavigationItem(title: "Child")) { Text("Child") }
        let container = SettingsNavigationContainer(rootController: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        container.view.layoutIfNeeded()
        XCTAssertNotNil(container.view.window)
        let observer = RecordingParticipant()
        container.transitionParticipant = observer
        let pushed = expectation(description: "visible animated push completed")
        observer.onEnd = { _ in pushed.fulfill() }
        XCTAssertTrue(container.push(page, animated: true))
        XCTAssertNotNil(container.transitionState.transition, "The window-backed animation must be active")
        XCTAssertTrue(root.settingsPageNavigationBar.isLoaned)
        XCTAssertTrue(page.settingsPageNavigationBar.isLoaned)
        XCTAssertFalse(root.settingsPageNavigationBar.contentController.parent === root)
        XCTAssertFalse(page.settingsPageNavigationBar.contentController.parent === page)
        await fulfillment(of: [pushed], timeout: 3)
        XCTAssertTrue(root.settingsPageNavigationBar.contentController.parent === root)
        XCTAssertTrue(page.settingsPageNavigationBar.contentController.parent === page)
        XCTAssertTrue(root.settingsPageNavigationBar.contentController.view.superview === root.settingsPageNavigationBar)
        XCTAssertTrue(page.settingsPageNavigationBar.contentController.view.superview === page.settingsPageNavigationBar)
        observer.onEnd = nil
        XCTAssertTrue(container.beginInteractivePop())
        container.updateInteractivePop(translation: 80)
        container.endInteractivePop(velocity: 0, cancelled: true, animated: false)
        XCTAssertTrue(container.viewControllers.last === page)
        XCTAssertTrue(root.settingsPageNavigationBar.contentController.parent === root)
        XCTAssertTrue(page.settingsPageNavigationBar.contentController.parent === page)
        let popped = expectation(description: "visible animated pop completed")
        observer.onEnd = { _ in popped.fulfill() }
        XCTAssertTrue(container.pop(animated: true))
        await fulfillment(of: [popped], timeout: 3)
        XCTAssertTrue(container.viewControllers.last === root)
        XCTAssertTrue(root.settingsPageNavigationBar.contentController.parent === root)
        XCTAssertTrue(page.settingsPageNavigationBar.contentController.parent === page)
    }
}

private final class AppearanceController: UIViewController {
    var events: [String] = []
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); events.append("willAppear") }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); events.append("didAppear") }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); events.append("willDisappear") }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); events.append("didDisappear") }
}

@MainActor
private final class RecordingParticipant: SettingsNavigationTransitionParticipant {
    var progress: [CGFloat] = []
    var results: [Bool] = []
    var onEnd: ((Bool) -> Void)?
    func navigationTransitionWillBegin(in container: UIView, from: UIViewController,
                                       to: UIViewController, isPush: Bool) {}
    func navigationTransitionDidUpdate(progress: CGFloat, isPush: Bool) { self.progress.append(progress) }
    func navigationTransitionDidEnd(completed: Bool) { results.append(completed); onEnd?(completed) }
}
