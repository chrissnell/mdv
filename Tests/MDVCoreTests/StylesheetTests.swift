import AppKit
import XCTest
@testable import MDVCore

final class StylesheetTests: XCTestCase {
    private func body(_ css: String, dark: Bool = false, scale: CGFloat = 1) -> StyleNode {
        .body(Stylesheet([css], dark: dark, scale: scale))
    }

    func testInheritanceAndEm() {
        let b = body("body { font-size: 20px; color: #f00; padding: 9px } h1 { font-size: 2em; margin: 1em 0 } ")
        let h1 = b.child("h1").style
        XCTAssertEqual(h1.fontSize, 40)
        XCTAssertEqual(h1.margin.top, 40)
        XCTAssertEqual(h1.color, CSSColor.parse("red"))
        XCTAssertEqual(h1.padding.top, 0)
    }

    func testSpecificityBeatsOrder() {
        let b = body("pre code { font-size: 10px } .x { font-size: 30px } code { font-size: 20px }")
        XCTAssertEqual(b.child("code").style.fontSize, 20)
        XCTAssertEqual(b.child("pre").child("code").style.fontSize, 10)
        XCTAssertEqual(b.child("pre").child("code", "x").style.fontSize, 30)
    }

    func testVariablesFollowColorScheme() {
        let css = ":root { --c: #fff } @media (prefers-color-scheme: dark) { :root { --c: #000 } } p { color: var(--c); background: var(--nope, #123456) }"
        XCTAssertEqual(body(css).child("p").style.color, CSSColor.parse("white"))
        XCTAssertEqual(body(css, dark: true).child("p").style.color, CSSColor.parse("black"))
        XCTAssertEqual(body(css).child("p").style.background, CSSColor.parse("#123456"))
    }

    func testShorthandsAndScale() {
        let s = body("p { margin: 1px 2px 3px; border-left: 4px solid rgb(1, 2, 3) }", scale: 2).child("p").style
        XCTAssertEqual(s.margin, Edges(top: 2, right: 4, bottom: 6, left: 4))
        XCTAssertEqual(s.borderWidth, Edges(top: 0, right: 0, bottom: 0, left: 8))
        XCTAssertEqual(s.borderColor, CSSColor.parse("#010203"))
    }

    func testMalformedInputIsSurvivable() {
        for css in ["p {", "}}}", "/* open", "@media (x) { p {", "p { color: var(--a }", ":root { --a: var(--a) } p { color: var(--a) }", "a:hover { color: red }"] {
            XCTAssertEqual(body(css).child("a").style.color, Style().color, css)
        }
    }

    func testColors() {
        XCTAssertEqual(CSSColor.parse("hsl(0, 100%, 50%)"), CSSColor.parse("#f00"))
        XCTAssertEqual(CSSColor.parse("#0f08")?.alphaComponent ?? 0, 0x88 / 255, accuracy: 0.001)
        XCTAssertNil(CSSColor.parse("bogus"))
    }
}
