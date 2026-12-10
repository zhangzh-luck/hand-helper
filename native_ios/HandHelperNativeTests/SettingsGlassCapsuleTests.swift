import XCTest
import UIKit
@testable import HandHelperNative

@MainActor
final class SettingsGlassCapsuleTests: XCTestCase {
    func testNavigationRowKeepsTrailingCapsuleDuringEditingAndPageLoan() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let row = SettingsGlassNavigationRow(frame: CGRect(x: 0, y: 50, width: 390, height: 60))
        row.update(item: SettingsPageNavigationItem(title: "", trailing: [.init(title: "编辑", systemImage: "") {}]))
        window.addSubview(row)
        row.layoutIfNeeded()
        let original = row.subviews.compactMap { $0 as? SettingsGlassCapsule }.first
        XCTAssertNotNil(original)
        row.update(item: SettingsPageNavigationItem(title: "", leading: [.init(title: "取消", systemImage: "xmark") {}],
                                                   trailing: [.init(title: "确认", systemImage: "checkmark", prominent: true) {}]))
        XCTAssertTrue(row.subviews.compactMap { $0 as? SettingsGlassCapsule }.contains { $0 === original })
        row.prepareForPageTransition()
        XCTAssertFalse(original?.isGlassLent ?? true)
        XCTAssertEqual(original?.content, .symbol("checkmark"))
    }

    func testLayoutAndStableIdentityAcrossContentChanges() {
        let capsule = SettingsGlassCapsule()
        let contentView = capsule.contentView
        let glassView = capsule.transitionView
        capsule.update(content: .symbol("xmark"), accessibilityLabel: "取消", tint: nil) {}
        XCTAssertEqual(capsule.intrinsicContentSize, CGSize(width: 44, height: 44))
        capsule.update(content: .text("编辑资料"), accessibilityLabel: "编辑资料", tint: nil) {}
        XCTAssertGreaterThan(capsule.intrinsicContentSize.width, 44)
        XCTAssertEqual(capsule.intrinsicContentSize.height, 44)
        XCTAssertTrue(capsule.contentView === contentView)
        XCTAssertTrue(capsule.transitionView === glassView)
    }

    func testActivationAndDisabledState() {
        let capsule = SettingsGlassCapsule()
        var count = 0
        capsule.update(content: .symbol("checkmark"), accessibilityLabel: "确认", tint: .systemPurple) { count += 1 }
        XCTAssertTrue(capsule.accessibilityActivate())
        XCTAssertEqual(count, 1)
        capsule.update(content: .symbol("checkmark"), accessibilityLabel: "确认", tint: .systemPurple, enabled: false) { count += 1 }
        XCTAssertFalse(capsule.accessibilityActivate())
        XCTAssertEqual(count, 1)
    }

    func testGlassLoanRequiresSameWindowAndReturnsToOwner() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let capsule = SettingsGlassCapsule(frame: CGRect(x: 10, y: 40, width: 44, height: 44))
        let host = UIView(frame: window.bounds)
        window.addSubview(capsule)
        window.addSubview(host)
        capsule.layoutIfNeeded()
        XCTAssertTrue(capsule.lendGlass(to: host))
        XCTAssertTrue(capsule.isGlassLent)
        XCTAssertTrue(capsule.transitionView.superview === host)
        capsule.returnGlass()
        XCTAssertFalse(capsule.isGlassLent)
        XCTAssertTrue(capsule.transitionView.superview === capsule)
    }
}
