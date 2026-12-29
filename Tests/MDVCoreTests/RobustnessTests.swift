import AppKit
import XCTest
@testable import MDVCore

/// Documents that are large, hostile or both.
final class RobustnessTests: XCTestCase {
    private let sheet = Stylesheet([baseCSS], dark: false)

    private func makeView(_ size: NSSize = NSSize(width: 700, height: 600)) -> (MarkdownView, NSWindow) {
        let view = MarkdownView(frame: NSRect(origin: .zero, size: size))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.layoutIfNeeded()
        return (view, window)
    }

    private func wait(_ timeout: TimeInterval = 20, until done: () -> Bool) {
        let end = Date() + timeout
        while !done(), Date() < end { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
        XCTAssertTrue(done())
    }

    func testDeepNestingRendersAsText() {
        let n = 20_000
        let samples = [
            String(repeating: ">", count: n) + " needle",
            String(repeating: "<b>", count: n) + "needle",
            "<div>" + String(repeating: "<b>", count: n) + "needle</div>",
            String(repeating: "*a **a ", count: 2000) + "needle" + String(repeating: "b** b*", count: 2000),
            (0..<300).map { String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n") + " needle",
        ]
        for (i, sample) in samples.enumerated() {
            XCTAssertTrue(Renderer.render(sample, sheet: sheet, baseURL: nil).text.string.contains("needle"), "sample \(i)")
        }
    }

    func testRepetitionStaysLinear() {
        let start = Date()
        let headings = Renderer.render(String(repeating: "# a\n\n", count: 8000), sheet: sheet, baseURL: nil)
        XCTAssertEqual(headings.anchors.count, 8000)
        XCTAssertNotNil(headings.anchors["a-7999"])
        let comments = Renderer.render("<div>shown\n" + String(repeating: "<!-- ", count: 8000), sheet: sheet, baseURL: nil)
        XCTAssertEqual(comments.text.string, "shown \n")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)     // was over five seconds
        let long = Renderer.render("<div>a<!-- " + String(repeating: "x", count: 3_000_000) + " -->b</div>", sheet: sheet, baseURL: nil)
        XCTAssertEqual(long.text.string, "ab\n")
    }

    func testDeepNestingInALargeFileSurvivesTheBackgroundRender() {
        let (view, window) = makeView()
        defer { window.close() }
        let nested = [">", "<b>"].map { String(repeating: $0, count: 1000) + " x\n\n" }.joined()
        view.load(String(repeating: "word\n\n", count: 20_000) + nested + "The end.", baseURL: nil)
        wait { view.textView.string.contains("The end.") }
    }

    /// In place, AppKit takes over two seconds for this; emptied first, tens of milliseconds.
    func testReloadingALargeDocumentIsNotQuadratic() {
        let (view, window) = makeView()
        defer { window.close() }
        let text = String(repeating: "Some *text* with `code` and [l](u.md).\n\n", count: 12_500)
        view.load(text + "First.", baseURL: nil)
        wait { view.textView.string.contains("First.") }
        view.load(text + "Second.", baseURL: nil)
        var worst: TimeInterval = 0
        wait {
            let start = Date()
            RunLoop.main.run(mode: .default, before: Date())
            worst = max(worst, Date().timeIntervalSince(start))
            return view.textView.string.contains("Second.")
        }
        XCTAssertLessThan(worst, 1.5)
    }

    func testReloadKeepsTheScrollPosition() {
        let (view, window) = makeView()
        defer { window.close() }
        let text = (1...800).map { "Paragraph \($0)\n\n" }.joined()
        view.load(text, baseURL: nil)
        view.textView.layoutManager?.ensureLayout(for: view.textView.textContainer!)
        view.contentView.scroll(to: NSPoint(x: 0, y: 9000))
        RunLoop.main.run(until: Date() + 0.05)
        let before = view.contentView.bounds.minY
        XCTAssertGreaterThan(before, 5000)
        view.load(text + "more", baseURL: nil)
        RunLoop.main.run(until: Date() + 0.05)
        XCTAssertEqual(view.contentView.bounds.minY, before, accuracy: 1)
    }

    func testEditsElsewhereLeaveTheSameTextInViewAndSelected() {
        let (view, window) = makeView()
        defer { window.close() }
        let lines = (1...800).map { "Paragraph \($0)" }
        view.load(lines.joined(separator: "\n\n"), baseURL: nil)
        view.textView.layoutManager?.ensureLayout(for: view.textView.textContainer!)
        view.contentView.scroll(to: NSPoint(x: 0, y: 9000))
        RunLoop.main.run(until: Date() + 0.05)

        func top() -> (String, CGFloat) {
            let text = view.textView, y = view.contentView.bounds.minY - text.textContainerOrigin.y
            let glyph = text.layoutManager!.glyphIndex(for: NSPoint(x: 0, y: y), in: text.textContainer!)
            let line = text.layoutManager!.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let string = text.string as NSString
            return (string.substring(with: string.paragraphRange(for: NSRange(location: glyph, length: 0))), y - line.minY)
        }
        let before = top()
        view.textView.setSelectedRange((view.textView.string as NSString).range(of: "Paragraph 400"))

        var edited = lines
        edited[700] = "Changed near the end"
        edited.insert(contentsOf: (1...50).map { "New \($0)" }, at: 3)
        view.load(edited.joined(separator: "\n\n"), baseURL: nil)
        RunLoop.main.run(until: Date() + 0.05)
        XCTAssertEqual(top().0, before.0)
        XCTAssertEqual(top().1, before.1, accuracy: 1)
        XCTAssertEqual((view.textView.string as NSString).substring(with: view.textView.selectedRange()), "Paragraph 400")
    }

    func testPositionMap() {
        func moved(_ needle: String, _ old: String, _ new: String) -> String {
            let index = PositionMap(from: old, to: new).map((old as NSString).range(of: needle).location)
            XCTAssertLessThanOrEqual(index, new.utf16.count)
            return String((new as NSString).substring(from: index).prefix(5))
        }
        let old = "alpha\nbravo\nsame\ncharl\nsame\ndelta\n"
        XCTAssertEqual(moved("delta", old, old), "delta")
        XCTAssertEqual(moved("delta", old, "new\n" + old), "delta")
        XCTAssertEqual(moved("charl", old, "x\nalpha\nbravo\nsame\ncharl\nsame\ndelta!\n"), "charl")
        XCTAssertEqual(moved("same\ndelta", old, "x\nalpha\nbravo\nsame\ncharl\nsame\ndelta\nend\n"), "same\n")
        // Edited in place, with changes either side: lands on the new version of the line.
        XCTAssertEqual(moved("charl", old, "x\nalpha\nbravo\nsame\nCHARL\nsame\ndelta\nend\n"), "CHARL")
        XCTAssertEqual(moved("charl", old, ""), "")
        XCTAssertEqual(PositionMap(from: "", to: "abc").map(0), 0)
        for index in 0...old.utf16.count {
            for new in ["", "x", "delta\nalpha\n", "same\n", old + old] {
                XCTAssertTrue((0...new.utf16.count).contains(PositionMap(from: old, to: new).map(index)))
            }
        }
    }

    func testOnlyRegularFilesWithinTheLimitAreRead() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(count: 100).write(to: file)
        XCTAssertEqual(ImageLoader.read(file, limit: 100)?.count, 100)
        XCTAssertNil(ImageLoader.read(file, limit: 99))
        XCTAssertNil(ImageLoader.read(URL(fileURLWithPath: "/dev/zero"), limit: 100))
        XCTAssertNil(ImageLoader.read(URL(fileURLWithPath: "/tmp"), limit: .max))
    }

    func testLargeImagesAreScaledDownButKeepTheirSize() throws {
        func png(_ w: Int, _ h: Int) throws -> Data {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }
        let large = try XCTUnwrap(ImageLoader.decode(png(6000, 300)))
        XCTAssertEqual(large.size.width, 6000, accuracy: 1)
        XCTAssertEqual(large.size.height, 300, accuracy: 1)
        XCTAssertEqual(large.representations.first?.pixelsWide, 4096)
        XCTAssertEqual(ImageLoader.decode(try png(20, 10))?.size, NSSize(width: 20, height: 10))
        XCTAssertNil(ImageLoader.decode(Data("not an image".utf8)))
    }
}
