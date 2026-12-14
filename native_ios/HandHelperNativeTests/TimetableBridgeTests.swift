import XCTest
@testable import HandHelperNative

final class TimetableBridgeTests: XCTestCase {
    func testPreviewOnlyContainsCourseFields() throws {
        let json = #"{"term":"2026-2027-1","week":"","entries":[{"index":0,"weekday":4,"name":"测试课程","weeks":[1,3],"startPeriod":1,"endPeriod":2}],"notes":["实践 1-2周"],"url":"https://example.org/?ticket=private"}"#
        let page = try TimetableBridge.decode(json)
        XCTAssertEqual(page.entries.first?.weeks, [1, 3])
        XCTAssertEqual(page.notes, ["实践 1-2周"])
        let saved = try JSONEncoder().encode(page)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("private"))
        XCTAssertThrowsError(try TimetableBridge.decode(json.replacingOccurrences(of: #""week":"""#, with: #""week":"2""#)))
        XCTAssertThrowsError(try TimetableBridge.decode(json.replacingOccurrences(of: "[1,3]", with: "[0,61]")))
        XCTAssertThrowsError(try TimetableBridge.decode(json.replacingOccurrences(of: #""endPeriod":2"#, with: #""endPeriod":14"#)))
    }
}
