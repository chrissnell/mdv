import AppKit
import XCTest
@testable import MDVCore

final class DiagramTests: XCTestCase {
    private static let helper = Bundle(for: DiagramTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("mdv-mermaid")
    private var view: MarkdownView!
    private var window: NSWindow!

    override func setUp() {
        DiagramLoader.helper = Self.helper
        view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = view
        window.layoutIfNeeded()
    }
    override func tearDown() { window.close(); view = nil }

    /// Unique per call, as drawn diagrams are cached for the whole process.
    private func source() -> String { "flowchart LR\na[\(UUID().uuidString)] --> b" }
    private func fence(_ source: String) -> String { "before\n\n```mermaid\n\(source)\n```\n\nafter" }
    /// Drawn diagrams, which can be clicked; ones holding a place can't.
    private var attachments: [DiagramAttachment] { shown(.link) }
    private func shown(_ key: NSAttributedString.Key) -> [DiagramAttachment] {
        var found: [DiagramAttachment] = []
        let storage = view.textView.textStorage!
        storage.enumerateAttribute(key, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            (value as? DiagramAttachment).map { found.append($0) }
        }
        return found
    }
    private func wait(_ timeout: TimeInterval = 8, until done: () -> Bool) {
        let end = Date() + timeout
        while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.02) }
    }

    func testSourceNeverFlashesBeforeTheDiagram() throws {
        let source = source()
        view.load(fence(source), baseURL: nil)
        XCTAssertFalse(view.textView.string.contains("flowchart LR"))
        XCTAssertEqual(shown(.attachment).count, 1, "a space holds its place")
        XCTAssertEqual(attachments.count, 0)
        wait { !attachments.isEmpty }
        XCTAssertEqual(attachments.count, 1)
        XCTAssertFalse(view.textView.string.contains("flowchart"))
        XCTAssertTrue(view.textView.string.hasPrefix("before\n") && view.textView.string.hasSuffix("after\n"))

        RunLoop.main.run(until: Date() + 0.1)
        let copy = try XCTUnwrap(view.textView.subviews.compactMap { $0 as? CopyButton }.first { !$0.isHidden })
        XCTAssertEqual(copy.codeBlock?.code, source, "copying gives the source")

        let first = attachments[0].image
        view.load(fence(source) + " edited", baseURL: nil)
        XCTAssertTrue(attachments.first?.image === first, "an unchanged diagram is reused at once")
    }

    func testBadDiagramsStayAsSource() {
        for source in ["flowchart LR\na[unclosed", "nonsense \(UUID())", "flowchart TB\n" + String(repeating: "a --> b\n", count: 10_000)] {
            view.load(fence(source), baseURL: nil)
            wait { view.textView.string.contains(source.prefix(12)) }
            XCTAssertEqual(attachments.count, 0)
            XCTAssertTrue(view.textView.string.contains(source.prefix(12)))
        }
    }

    func testEditedDiagramsKeepTheLastDrawingUntilRedrawn() throws {
        view.load(fence(source()), baseURL: nil)
        wait { !attachments.isEmpty }
        let old = try XCTUnwrap(attachments.first?.image)
        view.load(fence(source()), baseURL: nil)
        XCTAssertTrue(shown(.attachment).first?.image === old)
        wait { !attachments.isEmpty }
        XCTAssertFalse(attachments.first?.image === old)

        window.appearance = NSAppearance(named: .darkAqua)
        XCTAssertFalse(view.textView.string.contains("flowchart"))
        XCTAssertNotNil(shown(.attachment).first?.image)
        wait { !attachments.isEmpty }
        XCTAssertEqual(attachments.count, 1)
    }

    func testOtherCodeIsUntouched() {
        view.load("```swift\nlet a = 1\n```", baseURL: nil)
        XCTAssertTrue(view.textView.string.contains("let a = 1"))
    }

    func testDiagramsInListsAndQuotesDraw() {
        view.load("- item\n\n  ```mermaid\n  \(source().replacingOccurrences(of: "\n", with: "\n  "))\n  ```\n\n> ```mermaid\n> pie\n> \"a\": 1\n> \"\(UUID())\": 2\n> ```", baseURL: nil)
        wait { attachments.count == 2 }
        XCTAssertEqual(attachments.count, 2)
    }

    /// A helper that never answers, crashes or floods must not take the app with it.
    func testMisbehavingHelpersAreContained() throws {
        let diagram = Diagram(source: "flowchart LR\na-->b", theme: [:])
        for script in ["exec sleep 60", "kill -SEGV $$", "exec cat /dev/zero", "exit 0", "exec 0<&-; exit 1"] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sh")
            defer { try? FileManager.default.removeItem(at: file) }
            try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            DiagramLoader.helper = file
            let start = Date()
            XCTAssertNil(DiagramLoader.draw(diagram), script)
            XCTAssertLessThan(Date().timeIntervalSince(start), 10, script)
        }
        DiagramLoader.helper = URL(fileURLWithPath: "/nonexistent")
        XCTAssertNil(DiagramLoader.draw(diagram))
    }

    func testPrintingDrawsDiagrams() {
        view.load(fence(source()), baseURL: nil)
        wait { !attachments.isEmpty }
        let page = view.printOperation().view as? NSTextView
        XCTAssertFalse(page?.string.contains("flowchart") ?? true)
    }

    func testThemeFollowsThePage() {
        let light = Stylesheet([baseCSS], dark: false), dark = Stylesheet([baseCSS], dark: true)
        let themes = [light, dark].map { Renderer.render("```mermaid\na\n```", sheet: $0, baseURL: nil).diagrams[0].theme }
        XCTAssertEqual(themes[0]["background"], "#ffffff")
        XCTAssertEqual(themes[1]["background"], "#1c1c1f")
        XCTAssertNotEqual(themes[0]["primaryColor"], themes[1]["primaryColor"])
    }

    func testWideDiagramsFitTheColumn() throws {
        view.load(fence("flowchart LR\n" + (0..<12).map { "a\($0)[\(UUID().uuidString)] --> a\($0 + 1)" }.joined(separator: "\n")), baseURL: nil)
        wait { !attachments.isEmpty }
        let layout = try XCTUnwrap(view.textView.layoutManager), container = try XCTUnwrap(view.textView.textContainer)
        layout.ensureLayout(for: container)
        let glyph = layout.glyphIndexForCharacter(at: (view.textView.string as NSString).range(of: "\u{FFFC}").location)
        let x = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX + layout.location(forGlyphAt: glyph).x
        XCTAssertGreaterThanOrEqual(x, container.lineFragmentPadding)
        XCTAssertLessThanOrEqual(x + layout.attachmentSize(forGlyphAt: glyph).width, container.size.width - container.lineFragmentPadding + 0.5)
    }

    func testClickingOpensTheDiagram() throws {
        view.load(fence(source()), baseURL: nil)
        wait { !attachments.isEmpty }
        XCTAssertTrue(view.textView(view.textView, clickedOnLink: try XCTUnwrap(attachments.first), at: 0))
        let opened = try XCTUnwrap(NSApp.windows.first { $0 is DiagramWindow && $0.isVisible })
        opened.cancelOperation(nil)
        XCTAssertFalse(opened.isVisible)
    }
}
