import XCTest
import UIKit
import SwiftUI
@testable import HandHelperNative

@MainActor
final class SettingsNavigationContainerTests: XCTestCase {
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
    func navigationTransitionWillBegin(in container: UIView, from: UIViewController,
                                       to: UIViewController, isPush: Bool) {}
    func navigationTransitionDidUpdate(progress: CGFloat, isPush: Bool) { self.progress.append(progress) }
    func navigationTransitionDidEnd(completed: Bool) { results.append(completed) }
}
