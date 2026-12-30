import XCTest
@testable import MoE

@MainActor
final class YjsBridgeTests: XCTestCase {
    func testShippedBundleMakesAnUpdate() throws {
        let update = try YjsBridge.replaceText(documentBase64: "", text: "First line\n\nSecond line")
        XCTAssertFalse(update.isEmpty)
        XCTAssertNotNil(Data(base64Encoded: update), "the bridge must return a base64 Yjs update")
    }

    func testEmptyTextStillMakesAParagraph() throws {
        let update = try YjsBridge.replaceText(documentBase64: "", text: "")
        XCTAssertFalse(update.isEmpty)
        XCTAssertNotNil(Data(base64Encoded: update))
    }
}
