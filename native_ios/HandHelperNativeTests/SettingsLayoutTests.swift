import SwiftUI
import UIKit
import XCTest
@testable import HandHelperNative

final class SettingsLayoutTests: XCTestCase {
    @MainActor
    func testMeasuredSettingsRows() {
        let state = AppState(api: MockAPIClient(), sessionStore: SettingsLayoutSessionStore())
        var frames: [String: CGRect] = [:]
        let host = UIHostingController(rootView: SettingsView(state: state)
            .onPreferenceChange(SettingsRowFramesKey.self) { frames = $0 })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        host.view.layoutIfNeeded()

        let names = ["时间设置", "个性化", "生活首页", "数据与导入", "AI 模型配置", "关于航的助手"]
        let rows = names.compactMap { frames[$0] }
        let rowFrames = rows.map {
            String(format: "y=%.1f h=%.1f", $0.minY, $0.height)
        }.joined(separator: ", ")
        print("SETTINGS_ROW_FRAMES: \(rowFrames)")
        guard rows.count == names.count else { XCTFail("Missing settings rows: \(names.filter { frames[$0] == nil })"); return }
        let preferenceRows = Array(rows[0...2])
        let dataAndAssistantRows = Array(rows[3...5])
        for row in preferenceRows + dataAndAssistantRows {
            XCTAssertGreaterThanOrEqual(row.height, 56)
            XCTAssertLessThanOrEqual(row.height, 60)
        }
        for group in [preferenceRows, dataAndAssistantRows] {
            for index in 1..<group.count {
                let gap = group[index].minY - group[index - 1].maxY
                XCTAssertLessThanOrEqual(abs(gap), 1, "Separators should sit at adjacent row boundaries")
            }
        }
        let preferenceHeight = preferenceRows[2].maxY - preferenceRows[0].minY
        let dataAndAssistantHeight = dataAndAssistantRows[2].maxY - dataAndAssistantRows[0].minY
        XCTAssertEqual(preferenceHeight, 168, accuracy: 0.5)
        XCTAssertEqual(dataAndAssistantHeight, 168, accuracy: 0.5)
        guard let header = frames["个人资料头部"] else { XCTFail("Missing profile header"); return }
        let headerToPreferences = preferenceRows[0].minY - header.maxY
        XCTAssertGreaterThan(headerToPreferences, 0)
        let preferencesToDataAndAssistant = dataAndAssistantRows[0].minY - preferenceRows[2].maxY
        XCTAssertGreaterThan(preferencesToDataAndAssistant, 0)
    }
}

private final class SettingsLayoutSessionStore: SessionStore {
    private(set) var cookie: String?
    func save(cookie: String) { self.cookie = cookie }
    func clear() -> Bool { cookie = nil; return true }
}
