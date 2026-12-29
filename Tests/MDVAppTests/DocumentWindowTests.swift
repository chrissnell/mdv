import XCTest
@testable import mdv_app

final class DocumentWindowTests: XCTestCase {
    /// Closing a piped document deletes its folder, so nothing else may look like one.
    func testOnlySpooledInputCountsAsPiped() {
        let temporary = FileManager.default.temporaryDirectory
        XCTAssertTrue(DocumentWindow.isPiped(temporary.appendingPathComponent("mdv.a1B2c3/stdin.md")))
        for path in ["mdv.a1B2c3/notes.md", "other/stdin.md", "stdin.md", "x/mdv.a1B2c3/stdin.md"] {
            XCTAssertFalse(DocumentWindow.isPiped(temporary.appendingPathComponent(path)), path)
        }
        XCTAssertFalse(DocumentWindow.isPiped(URL(fileURLWithPath: "/Users/me/mdv.a1B2c3/stdin.md")))
    }
}
