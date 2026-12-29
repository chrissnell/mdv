import AppKit
import XCTest
@testable import MDVCore

final class RendererTests: XCTestCase {
    private func render(_ md: String) -> RenderedDocument {
        Renderer.render(md, sheet: Stylesheet([baseCSS], dark: false), baseURL: URL(fileURLWithPath: "/docs/readme.md"))
    }
    private func attribute(_ key: NSAttributedString.Key, of needle: String, in doc: RenderedDocument) -> Any? {
        let r = (doc.text.string as NSString).range(of: needle)
        XCTAssertNotEqual(r.location, NSNotFound, needle)
        return doc.text.attribute(key, at: r.location, effectiveRange: nil)
    }

    /// Scroll views only lay out properly inside a window; this one is never shown.
    private func host(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.layoutIfNeeded()
        return window
    }

    func testInlineStyles() {
        let doc = render("plain **bold** ~~gone~~ `code` [link](other.md)")
        XCTAssertEqual(doc.text.string, "plain bold gone code link\n")
        XCTAssertNotNil(attribute(.strikethroughStyle, of: "gone", in: doc))
        XCTAssertNotNil(attribute(.chip, of: "code", in: doc))
        XCTAssertEqual(attribute(.link, of: "link", in: doc) as? String, "other.md")
    }

    func testLists() {
        XCTAssertEqual(render("3. a\n4. b\n   - c").text.string, "3.\ta\n4.\tb\n◦\tc\n".replacingOccurrences(of: "◦", with: "•"))
        XCTAssertEqual(render("- a\n  - b").text.string, "•\ta\n◦\tb\n")
    }

    func testCodeBlockKeepsTextAndHighlights() {
        let doc = render("```swift\nlet x = \"hi\" // note\n```")
        XCTAssertEqual(doc.text.string, "let x = \"hi\" // note\n")
        let colors = ["let", "\"hi\"", "// note"].map { attribute(.foregroundColor, of: $0, in: doc) as? NSColor }
        XCTAssertEqual(Set(colors).count, 3)
    }

    func testTableCells() {
        let doc = render("| a | b |\n|--|--:|\n| 1 | 2 |")
        XCTAssertEqual(doc.text.string, "a\nb\n1\n2\n")
        let style = attribute(.paragraphStyle, of: "2", in: doc) as? NSParagraphStyle
        let cell = style?.textBlocks.first as? NSTextTableBlock
        XCTAssertEqual(cell?.startingRow, 1)
        XCTAssertEqual(cell?.startingColumn, 1)
        XCTAssertEqual(style?.alignment, .right)
    }

    func testAnchorsMatchGitHub() {
        let doc = render("# What's New?\n\n## API `v2`\n\n## API v2")
        XCTAssertEqual(Set(doc.anchors.keys), ["whats-new", "api-v2", "api-v2-1"])
    }

    func testAlertsFrontMatterFootnotesAndHTML() {
        XCTAssertEqual(render("> [!NOTE]\n> hi").text.string, "Note\nhi\n")
        XCTAssertEqual(render("> [!note] hi").text.string, "[!note] hi\n")
        XCTAssertEqual(render("---\ntitle: x\n---\nbody").text.string, "title: x\nbody\n")
        XCTAssertEqual(render("---\n\nbody").text.string, "\nbody\n")
        XCTAssertNotNil(render("a[^1]\n\n[^1]: b").anchors["fn-1"])
        XCTAssertEqual(render("<!-- no --><p align=\"center\">a <b>b</b> &amp; c</p>").text.string, "a b & c\n")
    }

    func testHighlighterRangesStayInBounds() {
        let samples = ["\"unterminated", "'\\", "/* open", "<a href=\"", "日本 = \"語\" # x", "'''", "+a\n-b\n", "1.", ""]
        for lang in ["swift", "python", "json", "html", "yaml", "sh", "diff", "css", "sql"] {
            for s in samples {
                for t in Highlighter.tokens(s, language: lang) {
                    XCTAssertLessThanOrEqual(NSMaxRange(t.range), s.utf16.count, "\(lang): \(s)")
                }
            }
        }
    }

    func testRelativeLinks() {
        let base = URL(fileURLWithPath: "/docs/readme.md")
        XCTAssertEqual(Renderer.resolve("../a%20b.md", base)?.path, "/a b.md")
        XCTAssertEqual(Renderer.resolve("https://x.dev/a", base)?.absoluteString, "https://x.dev/a")
        XCTAssertEqual(Renderer.resolve("img.png?raw=true", base)?.path, "/docs/img.png")
        XCTAssertEqual(Renderer.resolve("/a.md#top", nil)?.path, "/a.md")
        XCTAssertNil(Renderer.resolve("", base))
    }

    func testHashesInPathsAreNotFragments() {
        let base = URL(fileURLWithPath: "/docs/C#/readme.md")
        let plain = Renderer.resolve("other.md", base)
        XCTAssertEqual(plain?.path, "/docs/C#/other.md")
        XCTAssertNil(plain?.fragment)
        let anchored = Renderer.resolve("f%23.md?x#some-heading", base)
        XCTAssertEqual(anchored?.path, "/docs/C#/f#.md")
        XCTAssertEqual(anchored?.fragment, "some-heading")
    }

    func testInlineHTMLLinks() {
        let doc = render("see <a href=\"https://x.dev/?a=1&amp;b=2\">the *site*</a> now")
        XCTAssertEqual(doc.text.string, "see the site now\n")
        for word in ["the", "site"] { XCTAssertEqual(attribute(.link, of: word, in: doc) as? String, "https://x.dev/?a=1&b=2") }
        XCTAssertNil(attribute(.link, of: "now", in: doc))
        let block = render("<p><a href=\"https://x.dev/?a=1&amp;b=2\">here</a></p>")
        XCTAssertEqual(attribute(.link, of: "here", in: block) as? String, "https://x.dev/?a=1&b=2")
    }

    func testFrontMatterWithWindowsLineEndingsOrByteOrderMark() {
        for source in ["---\r\ntitle: x\r\n---\r\nbody\r\n", "\u{feff}---\ntitle: x\n---\nbody\n"] {
            let (front, body) = Renderer.splitFrontMatter(source)
            XCTAssertEqual(front, "title: x")
            XCTAssertEqual(body, "body\n")
            XCTAssertEqual(render(source).text.string, "title: x\nbody\n")
        }
    }

    func testLargeFilesPreviewThenComplete() {
        let paragraph = "Some *text* with a 日本語 word.\n\n"
        let markdown = String(repeating: paragraph, count: 5000) + "The end."
        XCTAssertTrue(markdown.hasPrefix(MarkdownView.preview(of: markdown)))

        let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        view.load(markdown, baseURL: nil)
        XCTAssertGreaterThan(view.textView.string.count, 1000)
        XCTAssertFalse(view.textView.string.contains("The end."))
        let complete = expectation(for: NSPredicate { _, _ in view.textView.string.contains("The end.") }, evaluatedWith: nil)
        wait(for: [complete], timeout: 10)
    }

    func testPrintingCoversWholeDocument() {
        let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        view.load(String(repeating: "word\n\n", count: 20000) + "The end.", baseURL: nil)
        let printed = view.printOperation().view as? NSTextView
        XCTAssertTrue(printed?.string.contains("The end.") ?? false)
    }

    func testBoxEndingInABoxGetsAClosingLine() {
        let doc = render("> text\n>\n> ```\n> code\n> ```\n\nafter")
        XCTAssertEqual(doc.text.string, "text\ncode\n\nafter\n")
        let closing = doc.text.attribute(.paragraphStyle, at: 10, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(closing?.textBlocks.count, 1)
        XCTAssertEqual(render("> text").text.string, "text\n")
    }

    func testWrappedCodeChipsStayOutOfTheGutter() throws {
        let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let code = Array(repeating: "font-family", count: 30).joined(separator: " ")
        view.load("- **Properties:** `\(code)`.", baseURL: nil)
        let text = view.textView, storage = try XCTUnwrap(text.textStorage)
        let layout = try XCTUnwrap(text.layoutManager as? ChipLayoutManager)
        layout.ensureLayout(for: try XCTUnwrap(text.textContainer))

        let range = (storage.string as NSString).range(of: code)
        let chip = try XCTUnwrap(storage.attribute(.chip, at: range.location, effectiveRange: nil) as? ChipStyle)
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        let rects = layout.chipRects(chip, forCharacterRange: range)
        XCTAssertGreaterThan(rects.count, 3)
        for rect in rects {
            XCTAssertGreaterThanOrEqual(rect.minX, MarkdownTextView.bleed + style.headIndent - chip.style.padding.left - 0.5)
            XCTAssertLessThanOrEqual(rect.maxX, text.textContainer!.size.width)
        }
    }

    func testColumnsAreSizedByContent() throws {
        let doc = render("| a | b |\n|---|---|\n| x | a much longer cell of text |")
        func width(_ needle: String) throws -> CGFloat {
            let style = try XCTUnwrap(attribute(.paragraphStyle, of: needle, in: doc) as? NSParagraphStyle)
            return try XCTUnwrap(style.textBlocks.first).contentWidth
        }
        XCTAssertGreaterThan(try width("longer"), 2 * (try width("x")))
        XCTAssertEqual(try width("x") + width("longer"), 100, accuracy: 0.01)
    }

    func testShortCodeNeverSplitsAcrossLines() throws {
        // Slide the code across the line end; it should always land whole on one line.
        for n in 1...40 {
            let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            view.load(String(repeating: "i", count: n) + " some words then `--theme-name`, and on", baseURL: nil)
            let layout = try XCTUnwrap(view.textView.layoutManager)
            let range = (view.textView.string as NSString).range(of: "--theme-name")
            layout.ensureLayout(for: view.textView.textContainer!)
            let first = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: range.location), effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: NSMaxRange(range) - 1), effectiveRange: nil)
            XCTAssertEqual(first.minY, last.minY, "prefix \(n)")
        }
    }

    func testSubscriptAndSuperscript() throws {
        let doc = render("H<sub>2</sub>O x<sup>9</sup>")
        XCTAssertLessThan(try XCTUnwrap(attribute(.baselineOffset, of: "2", in: doc) as? CGFloat), 0)
        XCTAssertGreaterThan(try XCTUnwrap(attribute(.baselineOffset, of: "9", in: doc) as? CGFloat), 0)
    }

    func testTablesFillTheColumn() throws {
        let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 860, height: 600))
        view.load("text above\n\n| a | b | c |\n|---|---|---|\n| 1 | 2 | 3 |", baseURL: nil)
        let layout = try XCTUnwrap(view.textView.layoutManager), container = try XCTUnwrap(view.textView.textContainer)
        layout.ensureLayout(for: container)
        let range = (view.textView.string as NSString).range(of: "3\n")
        let style = view.textView.textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        let cell = layout.boundsRect(for: try XCTUnwrap(style?.textBlocks.first), glyphRange: range)
        // TextKit rounds each column down to a whole point.
        XCTAssertEqual(cell.maxX, container.size.width - container.lineFragmentPadding, accuracy: 3)
    }

    func testCopyButtonCopiesItsOwnBlock() throws {
        CopyButton.pasteboard = NSPasteboard.withUniqueName()
        defer { CopyButton.pasteboard.releaseGlobally(); CopyButton.pasteboard = .general }
        let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        let window = host(view)
        defer { window.close() }
        view.load("```\nfirst\n```\n\ntext\n\n```swift\nlet a = 1\n\n\tlet b = 2\n```\n", baseURL: nil)
        RunLoop.main.run(until: Date() + 0.1)

        let buttons = view.textView.subviews.compactMap { $0 as? CopyButton }.filter { !$0.isHidden }.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(buttons.count, 2)
        XCTAssertTrue(buttons.allSatisfy { view.textView.bounds.contains($0.frame) })
        buttons.last?.performClick(nil)
        XCTAssertEqual(CopyButton.pasteboard.string(forType: .string), "let a = 1\n\n\tlet b = 2")
        buttons.first?.performClick(nil)
        XCTAssertEqual(CopyButton.pasteboard.string(forType: .string), "first")
    }

    func testCopyButtonsAreReusedWhileScrolling() throws {
        let view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
        let window = host(view)
        defer { window.close() }
        view.load((1...100).map { "Block \($0)\n\n```\ncode \($0)\n```\n" }.joined(separator: "\n"), baseURL: nil)
        for y in stride(from: 0, through: 6000, by: 300) {
            view.contentView.scroll(to: NSPoint(x: 0, y: y))
            RunLoop.main.run(until: Date() + 0.01)
        }
        let buttons = view.textView.subviews.compactMap { $0 as? CopyButton }
        XCTAssertLessThan(buttons.count, 15)
        XCTAssertTrue(buttons.contains { !$0.isHidden && view.documentVisibleRect.intersects($0.frame) })
        XCTAssertTrue(view.printOperation().view?.subviews.contains { $0 is CopyButton } == false)
    }

    /// Apps built for macOS 26 don't paint a button that overrides `draw`. The test runner isn't
    /// one, so it can't reproduce that on screen; check for the override itself.
    func testCopyButtonLeavesDrawingToAppKit() {
        let draw = #selector(NSView.draw(_:))
        XCTAssertEqual(class_getMethodImplementation(CopyButton.self, draw), class_getMethodImplementation(NSButton.self, draw))
    }
}
