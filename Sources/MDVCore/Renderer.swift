import AppKit
import cmark_gfm
import cmark_gfm_extensions

public struct RenderedDocument {
    public let text: NSAttributedString
    public let anchors: [String: Int]
    public let body: Style
    /// Every diagram in the document, drawn or not.
    let diagrams: [Diagram]
}

/// Walks the cmark tree once, emitting an attributed string.
public final class Renderer {
    private typealias Node = UnsafeMutablePointer<cmark_node>
    private typealias Attributes = [NSAttributedString.Key: Any]

    /// Where block content lands: enclosing text blocks, plus indent within the innermost one.
    private struct Context {
        var node: StyleNode
        var blocks: [NSTextBlock] = []
        var indent: CGFloat = 0
        var alignment: NSTextAlignment?
    }

    private let out = NSMutableAttributedString()
    private let body: StyleNode
    private let baseURL: URL?
    private var anchors: [String: Int] = [:]
    private var repeats: [String: Int] = [:]        // last suffix used for a repeated heading
    private var pendingMargin: CGFloat = 0
    private var atStart = true              // first child of a box: its top margin collapses away
    private var endsWithBox = false         // the last block emitted draws its own box
    private var marker: (text: NSAttributedString, x: CGFloat)?
    private var footnotes = 0
    private var diagrams: [Diagram] = []
    private let drawing: (Diagram, Int) -> Drawing
    private lazy var diagramTheme = Diagram.theme(for: body.style, link: body.child("a").style.color)
    private var depth = 0
    /// Recursion stops here; anything nested deeper is shown as plain text.
    private static let maxDepth = 100

    private static let registerExtensions: Void = cmark_gfm_core_extensions_ensure_registered()

    /// `drawing` is asked for each diagram, with its position among them.
    public static func render(_ markdown: String, sheet: Stylesheet, baseURL: URL?,
                              drawing: @escaping (Diagram, Int) -> Drawing = { _, _ in .source }) -> RenderedDocument {
        let r = Renderer(sheet: sheet, baseURL: baseURL, drawing: drawing)
        r.run(markdown)
        return RenderedDocument(text: r.out, anchors: r.anchors, body: r.body.style, diagrams: r.diagrams)
    }

    private init(sheet: Stylesheet, baseURL: URL?, drawing: @escaping (Diagram, Int) -> Drawing) {
        self.drawing = drawing
        body = .body(sheet)
        self.baseURL = baseURL
    }

    private func run(_ source: String) {
        _ = Self.registerExtensions
        let (frontMatter, markdown) = Self.splitFrontMatter(source)
        out.beginEditing()
        defer { out.endEditing() }
        let context = Context(node: body)
        if let frontMatter { codeBlock(frontMatter, language: "yaml", cls: "frontmatter", context) }

        guard let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES) else { return }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        var text = markdown
        text.withUTF8 { bytes in
            bytes.withMemoryRebound(to: CChar.self) { cmark_parser_feed(parser, $0.baseAddress, $0.count) }
        }
        guard let doc = cmark_parser_finish(parser) else { return }
        defer { cmark_node_free(doc) }
        blocks(of: doc, context)
    }

    static func splitFrontMatter(_ source: String) -> (String?, String) {
        let s = source.unicodeScalars.first == "\u{feff}" ? String(source.unicodeScalars.dropFirst()) : source
        guard s.hasPrefix("---\n") || s.hasPrefix("---\r\n") else { return (nil, s) }
        // CRLF is a single Character, distinct from "\n".
        let lines = s.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        func isFence(_ l: Substring) -> Bool { l.trimmingCharacters(in: .whitespacesAndNewlines) == "---" }
        // Require a key on the next line so a leading thematic break isn't swallowed.
        guard lines.count > 2, lines[1].contains(":"),
              let end = lines.dropFirst().firstIndex(where: isFence) else { return (nil, s) }
        return (lines[1..<end].joined(separator: "\n"), lines[(end + 1)...].joined(separator: "\n"))
    }

    // MARK: Tree access

    private func children(_ node: Node) -> UnfoldFirstSequence<Node> {
        sequence(first: node) { cmark_node_next($0) }
    }
    private func type(_ node: Node) -> String {
        switch cmark_node_get_type(node) {
        // cmark reports these two as "<unknown>".
        case CMARK_NODE_FOOTNOTE_DEFINITION: return "footnote_definition"
        case CMARK_NODE_FOOTNOTE_REFERENCE: return "footnote_reference"
        default: return String(cString: cmark_node_get_type_string(node))
        }
    }
    private func literal(_ node: Node) -> String { cmark_node_get_literal(node).map { String(cString: $0) } ?? "" }

    private func plainText(_ node: Node) -> String {
        guard let iterator = cmark_iter_new(node) else { return "" }
        defer { cmark_iter_free(iterator) }
        var text = ""
        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { return text }
            guard let n = cmark_iter_get_node(iterator) else { continue }
            switch (type(n), event) {
            case ("text", _), ("code", _), ("code_block", _): text += literal(n)
            case ("softbreak", _), ("linebreak", _), ("paragraph", CMARK_EVENT_EXIT): text += " "
            default: break
            }
        }
    }

    // MARK: Blocks

    private func blocks(of parent: Node, _ c: Context) {
        guard let first = cmark_node_first_child(parent) else { return }
        guard depth < Self.maxDepth else {
            return leaf(c.node.child("p"), c) { self.append(self.plainText(parent), $0, [:]) }
        }
        depth += 1
        defer { depth -= 1 }
        for node in children(first) { block(node, c) }
    }

    private func block(_ node: Node, _ c: Context) {
        switch type(node) {
        case "paragraph":
            leaf(c.node.child("p"), c) { self.inlines(of: node, $0) }
        case "heading":
            let start = out.length
            leaf(c.node.child("h\(cmark_node_get_heading_level(node))"), c) { self.inlines(of: node, $0) }
            addAnchor(plainText(node), at: start)
        case "code_block":
            let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
            let language = info.split { " ,{:".contains($0) }.first.map(String.init) ?? ""
            if language.lowercased() == "mermaid", diagram(literal(node), c) { break }
            codeBlock(literal(node), language: language, cls: nil, c)
        case "block_quote":
            container(quoteNode(node, c), c) { self.blocks(of: node, $0) }
        case "list": list(node, c)
        case "thematic_break": rule(c)
        case "table": table(node, c)
        case "html_block": html(literal(node), c)
        case "footnote_definition": footnote(node, c)
        default: blocks(of: node, c)
        }
    }

    /// GitHub alerts: `> [!NOTE]` picks a class and replaces the tag with a title.
    private func quoteNode(_ node: Node, _ c: Context) -> StyleNode {
        guard let p = cmark_node_first_child(node), type(p) == "paragraph" else { return c.node.child("blockquote") }
        var tag = "", used: [Node] = []
        if let first = cmark_node_first_child(p) {
            for n in children(first) {
                if type(n) == "softbreak" || type(n) == "linebreak" { used.append(n); break }
                guard type(n) == "text" else { return c.node.child("blockquote") }
                tag += literal(n); used.append(n)
            }
        }
        let name = tag.trimmingCharacters(in: .whitespaces).lowercased()
        guard ["[!note]", "[!tip]", "[!important]", "[!warning]", "[!caution]"].contains(name) else {
            return c.node.child("blockquote")
        }
        let kind = String(name.dropFirst(2).dropLast())
        used.forEach { cmark_node_free($0) }
        let title = cmark_node_new(CMARK_NODE_HEADING)!
        cmark_node_set_heading_level(title, 6)
        let text = cmark_node_new(CMARK_NODE_TEXT)!
        cmark_node_set_literal(text, kind.capitalized)
        cmark_node_append_child(title, text)
        cmark_node_insert_before(p, title)
        if cmark_node_first_child(p) == nil { cmark_node_free(p) }
        return c.node.child("blockquote", kind)
    }

    private func topMargin(_ s: Style) -> CGFloat {
        defer { atStart = false; pendingMargin = 0 }
        return atStart ? 0 : max(pendingMargin, s.margin.top)
    }

    /// A box that holds other blocks. Without any box styling it only contributes margins.
    private func container(_ node: StyleNode, _ c: Context, box: Bool = true, _ content: (Context) -> Void) {
        let s = node.style
        let isBox = box && s.isBox
        var inner = c
        inner.node = node
        if isBox {
            flushMarker(c)
            inner.blocks.append(BoxBlock(s, top: topMargin(s), left: c.indent + s.margin.left))
            inner.indent = 0
            atStart = true
        } else {
            pendingMargin = max(pendingMargin, s.margin.top)
            inner.indent += s.margin.left
        }
        content(inner)
        if isBox, endsWithBox {
            // TextKit measures the outer box from its last line, ignoring a nested box's
            // bottom padding. A hairline paragraph gives it a line of its own to end on.
            hairline(in: inner.blocks, height: 1)
        }
        if isBox { endsWithBox = true }
        atStart = false
        pendingMargin = isBox ? s.margin.bottom : max(pendingMargin, s.margin.bottom)
    }

    /// A block whose content is text.
    private func leaf(_ node: StyleNode, _ c: Context, singleParagraph: Bool = true, _ content: (StyleNode) -> Void) {
        let s = node.style
        let start = out.length
        let paragraph = NSMutableParagraphStyle()
        var indent = c.indent + s.margin.left
        var blocks = c.blocks
        let top = topMargin(s)
        if s.isBox {
            // Leading sits below each line, so trim it from the bottom to keep boxes optically even.
            var trimmed = s
            trimmed.padding.bottom = max(0, s.padding.bottom - node.lineSpacing)
            blocks.append(BoxBlock(trimmed, top: top, left: singleParagraph && marker != nil ? 0 : indent))
            if marker == nil { indent = 0 }
        } else {
            paragraph.paragraphSpacingBefore = top
        }
        paragraph.textBlocks = blocks
        paragraph.lineSpacing = node.lineSpacing
        paragraph.alignment = c.alignment ?? s.textAlign
        paragraph.headIndent = indent
        paragraph.firstLineHeadIndent = indent
        if let m = marker {
            // Marker, tab, text: the hanging indent keeps wrapped lines aligned.
            marker = nil
            paragraph.firstLineHeadIndent = max(0, m.x)
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            out.append(m.text)
            out.append(NSAttributedString(string: "\t", attributes: node.attributes))
        }
        content(node)
        out.append(NSAttributedString(string: "\n", attributes: node.attributes))
        out.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: out.length - start))
        pendingMargin = s.margin.bottom
        endsWithBox = s.isBox
    }

    /// Gives a list marker its own line when the item doesn't open with text.
    private func flushMarker(_ c: Context) {
        guard marker != nil else { return }
        leaf(c.node.child("p"), c) { _ in }
        pendingMargin = 0
        atStart = true      // the block that follows sits right under its marker
    }

    private func codeBlock(_ raw: String, language: String, cls: String?, _ c: Context) {
        flushMarker(c)
        let code = raw.hasSuffix("\n") ? String(raw.dropLast()) : raw
        let blockStart = out.length
        leaf(c.node.child("pre", cls), c, singleParagraph: false) { pre in
            let node = pre.child("code")
            let start = self.out.length
            // `code` chip styling is reset inside `pre` by the base sheet.
            self.out.append(NSAttributedString(string: code, attributes: node.attributes))
            for token in Highlighter.tokens(code, language: language) {
                let t = node.child("span", token.cls)
                self.out.addAttributes(t.attributes, range: NSRange(location: start + token.range.location, length: token.range.length))
            }
        }
        markCode(code, in: c.node.child("pre", cls), from: blockStart)
    }

    /// Returns false if the diagram can't be drawn.
    private func diagram(_ source: String, _ c: Context) -> Bool {
        let diagram = Diagram(source: source, theme: diagramTheme)
        diagrams.append(diagram)
        let image: NSImage, isDrawn: Bool
        switch drawing(diagram, diagrams.count - 1) {
        case .image(let drawn): (image, isDrawn) = (drawn, true)
        case .pending(let standIn): (image, isDrawn) = (standIn, false)
        case .source: return false
        }
        flushMarker(c)
        let start = out.length, node = c.node.child("diagram")
        let attachment = DiagramAttachment(image, background: body.style.background ?? .textBackgroundColor)
        leaf(node, c, singleParagraph: false) { node in
            let text = NSMutableAttributedString(attachment: attachment)
            let link: Attributes = isDrawn ? [.link: attachment, .toolTip: "Click to enlarge"] : [:]
            text.addAttributes(node.attributes.merging(link) { $1 }, range: NSRange(location: 0, length: text.length))
            self.out.append(text)
        }
        markCode(source.hasSuffix("\n") ? String(source.dropLast()) : source, in: node, from: start)
        return true
    }

    /// Gives the block its copy button.
    private func markCode(_ code: String, in pre: StyleNode, from blockStart: Int) {
        let style = out.attribute(.paragraphStyle, at: blockStart, effectiveRange: nil) as? NSParagraphStyle
        if pre.style.isBox, let block = style?.textBlocks.last {
            let info = CodeBlock(code: code, block: block, color: pre.child("copy").style.color,
                                 background: pre.style.background ?? body.style.background ?? .textBackgroundColor)
            out.addAttribute(.codeBlock, value: info, range: NSRange(location: blockStart, length: out.length - blockStart))
        }
    }

    /// An empty paragraph of exactly the given height.
    private func hairline(in blocks: [NSTextBlock], height: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.textBlocks = blocks
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: paragraph]))
    }

    private func rule(_ c: Context) {
        flushMarker(c)
        let node = c.node.child("hr")
        let s = node.style
        hairline(in: c.blocks + [BoxBlock(s, top: topMargin(s), left: c.indent)], height: 1)
        pendingMargin = s.margin.bottom
        endsWithBox = true
    }

    // MARK: Lists

    private func list(_ node: Node, _ c: Context) {
        flushMarker(c)
        let ordered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
        let tight = cmark_node_get_list_tight(node) != 0
        let listNode = c.node.child(ordered ? "ol" : "ul", tight ? "tight" : nil)
        guard let first = cmark_node_first_child(node) else { return }
        let start = Int(cmark_node_get_list_start(node))
        let last = start + children(first).reduce(0) { n, _ in n + 1 } - 1

        container(listNode, c, box: false) { inner in   // list padding is the marker gutter
            let s = listNode.style
            let itemNode = listNode.child("li")
            let markerNode = itemNode.child("marker")
            let gap = itemNode.style.fontSize * 0.45
            // Padding is the gutter; widen it when the longest number wouldn't fit.
            var gutter = s.padding.left
            if ordered {
                let widest = NSAttributedString(string: "\(last).", attributes: markerNode.attributes).size().width
                gutter = max(gutter, widest + gap)
            }
            var item = inner
            item.node = itemNode
            item.indent += gutter
            for (i, n) in children(first).enumerated() {
                let text: NSAttributedString
                if type(n) == "tasklist" {
                    text = checkbox(cmark_gfm_extensions_get_tasklist_item_checked(n), itemNode)
                } else {
                    let label = ordered ? "\(start + i)." : ["•", "◦", "▪"][min(depth(listNode), 2)]
                    text = NSAttributedString(string: label, attributes: markerNode.attributes)
                }
                let width = text.size().width
                marker = (text, item.indent - gap - width)
                pendingMargin = max(pendingMargin, itemNode.style.margin.top)
                blocks(of: n, item)
                flushMarker(item)
                pendingMargin = tight ? itemNode.style.margin.bottom : max(pendingMargin, itemNode.style.margin.bottom)
            }
        }
    }

    private func depth(_ node: StyleNode) -> Int {
        sequence(first: node.parent) { $0?.parent }.prefix { $0 != nil }.reduce(0) { $0 + ($1?.tag == "ul" ? 1 : 0) }
    }

    private func checkbox(_ checked: Bool, _ node: StyleNode) -> NSAttributedString {
        let s = node.child("checkbox", checked ? "checked" : nil).style
        let attachment = NSTextAttachment()
        let config = NSImage.SymbolConfiguration(pointSize: s.fontSize, weight: .medium)
            .applying(.init(paletteColors: checked ? [.white, s.color] : [s.color]))
        let image = NSImage(systemSymbolName: checked ? "checkmark.square.fill" : "square",
                            accessibilityDescription: checked ? "Done" : "Not done")?.withSymbolConfiguration(config)
        attachment.image = image
        let size = image?.size ?? .zero
        attachment.bounds = NSRect(x: 0, y: (node.font.capHeight - size.height) / 2, width: size.width, height: size.height)
        let text = NSMutableAttributedString(attachment: attachment)
        text.addAttributes(node.attributes, range: NSRange(location: 0, length: text.length))
        return text
    }

    // MARK: Tables

    private func table(_ node: Node, _ c: Context) {
        flushMarker(c)
        let tableNode = c.node.child("table")
        let s = tableNode.style
        let columns = Int(cmark_gfm_extensions_get_table_columns(node))
        let alignments = cmark_gfm_extensions_get_table_alignments(node)
        guard columns > 0, let first = cmark_node_first_child(node) else { return }

        let table = NSTextTable()
        table.numberOfColumns = columns
        table.collapsesBorders = false
        table.hidesEmptyCells = false
        // Not a margin on the table: TextKit would subtract it from the table's width.
        let top = topMargin(s)
        if top > 0 { hairline(in: c.blocks, height: top) }
        table.setWidth(c.indent, type: .absoluteValueType, for: .margin, edge: .minX)

        var cells: [(block: CellBlock, column: Int)] = []
        var widths = [CGFloat](repeating: 0, count: columns)
        let widest = s.fontSize * 24        // past this, a column's text is expected to wrap

        for (r, row) in children(first).enumerated() {
            let header = type(row) == "table_header"
            let rowNode = tableNode.child("tr", header ? nil : (r % 2 == 0 ? "even" : "odd"))
            let cellNode = rowNode.child(header ? "th" : "td")
            guard let firstCell = cmark_node_first_child(row) else { continue }
            var style = cellNode.style
            style.background = style.background ?? rowNode.style.background
            style.padding.bottom = max(0, style.padding.bottom - cellNode.lineSpacing)
            for (col, cell) in children(firstCell).enumerated() where col < columns {
                let paragraph = NSMutableParagraphStyle()
                // Neighbours share an edge: keep only one of the two borders.
                var style = style
                if r > 0, style.borderWidth.bottom > 0 { style.borderWidth.top = 0 }
                if col > 0, style.borderWidth.right > 0 { style.borderWidth.left = 0 }
                let block = CellBlock(style, table: table, row: r, column: col)
                cells.append((block, col))
                paragraph.textBlocks = c.blocks + [block]
                paragraph.lineSpacing = cellNode.lineSpacing
                switch alignments?[col] {
                case UInt8(ascii: "c"): paragraph.alignment = .center
                case UInt8(ascii: "r"): paragraph.alignment = .right
                case UInt8(ascii: "l"): paragraph.alignment = .left
                default: paragraph.alignment = style.textAlign
                }
                let start = out.length
                inlines(of: cell, cellNode)
                if r < 200 {    // plenty to judge by
                    let content = out.attributedSubstring(from: NSRange(location: start, length: out.length - start))
                    widths[col] = max(widths[col], min(widest, ceil(content.size().width)))
                }
                out.append(NSAttributedString(string: "\n", attributes: cellNode.attributes))
                out.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: out.length - start))
            }
        }
        // TextKit gives every column the same width unless told otherwise. Share the space by content.
        let gutter = tableNode.child("tr").child("td").style.padding
        let shares = widths.map { max($0, s.fontSize * 2) + gutter.left + gutter.right }
        let total = shares.reduce(0, +)
        for (block, column) in cells { block.setContentWidth(shares[column] / total * 100, type: .percentageValueType) }
        pendingMargin = s.margin.bottom
        endsWithBox = true
    }

    // MARK: Footnotes

    private func footnote(_ node: Node, _ c: Context) {
        if footnotes == 0 { rule(c) }
        footnotes += 1
        anchors["fn-\(footnotes)"] = out.length
        var inner = c
        inner.node = c.node.child("footnote")
        let gutter = inner.node.style.fontSize * 1.8
        let text = NSAttributedString(string: "\(footnotes).", attributes: inner.node.child("marker").attributes)
        marker = (text, c.indent)
        inner.indent += gutter
        blocks(of: node, inner)
        flushMarker(inner)
    }

    // MARK: Inlines

    private func inlines(of parent: Node, _ node: StyleNode, _ extra: Attributes = [:]) {
        guard let first = cmark_node_first_child(parent) else { return }
        guard depth < Self.maxDepth else { return append(plainText(parent), node, extra) }
        depth += 1
        defer { depth -= 1 }
        var stack = [(node: node, extra: extra)]      // grows with inline HTML such as <kbd>…</kbd>
        for n in children(first) {
            let (current, extra) = stack.last!
            switch type(n) {
            case "text": append(literal(n), current, extra)
            case "softbreak": append(" ", current, extra)
            case "linebreak": append("\u{2028}", current, extra)
            case "code": code(literal(n), current.child("code"), extra)
            case "emph": inlines(of: n, current.child("em"), extra)
            case "strong": inlines(of: n, current.child("strong"), extra)
            case "strikethrough": inlines(of: n, current.child("del"), extra)
            case "link":
                let href = cmark_node_get_url(n).map { String(cString: $0) } ?? ""
                inlines(of: n, current.child("a"), extra.merging(linkAttributes(href)) { $1 })
            case "image":
                let src = cmark_node_get_url(n).map { String(cString: $0) } ?? ""
                image(src, alt: plainText(n), width: nil, current, extra)
            case "footnote_reference":
                let id = literal(n)
                append(id, current.child("sup").child("a"),
                       extra.merging(linkAttributes("#fn-\(id)")) { $1 }.merging(raise(current)) { $1 })
            case "html_inline": inlineHTML(literal(n), &stack)
            default: inlines(of: n, current, extra)
            }
        }
    }

    private func append(_ text: String, _ node: StyleNode, _ extra: Attributes) {
        let attributes = extra.isEmpty ? node.attributes : node.attributes.merging(extra) { $1 }
        out.append(NSAttributedString(string: text, attributes: attributes))
    }

    private func raise(_ node: StyleNode) -> Attributes { [.baselineOffset: node.style.fontSize * 0.33] }

    private func code(_ text: String, _ node: StyleNode, _ extra: Attributes) {
        let start = out.length
        append(text, node, extra)
        let range = NSRange(location: start, length: out.length - start)
        guard range.length > 0, let fill = node.style.background else { return }
        out.addAttributes([.backgroundColor: fill, .chip: ChipStyle(node.style, font: node.font)], range: range)
        // Kerning makes room for the chip's side padding without adding characters to copied text.
        let string = out.mutableString
        let last = string.rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1)
        out.addAttribute(.kern, value: node.style.padding.right, range: last)
        if start > 0, string.character(at: start - 1) != 10 {
            let before = string.rangeOfComposedCharacterSequence(at: start - 1)
            out.addAttribute(.kern, value: node.style.padding.left, range: before)
        }
    }

    private func linkAttributes(_ href: String) -> Attributes {
        href.isEmpty ? [:] : [.link: href, .toolTip: href]
    }

    private func image(_ src: String, alt: String, width: CGFloat?, _ node: StyleNode, _ extra: Attributes) {
        guard let url = Self.resolve(src, baseURL), ["file", "http", "https"].contains(url.scheme ?? "") else {
            return append(alt, node, extra)
        }
        let attachment = ImageAttachment(url: url, width: width.map { $0 * node.sheet.scale }, style: body.child("placeholder").style)
        let text = NSMutableAttributedString(attachment: attachment)
        var attributes = node.attributes.merging(extra) { $1 }
        if !alt.isEmpty, attributes[.toolTip] == nil { attributes[.toolTip] = alt }
        text.addAttributes(attributes, range: NSRange(location: 0, length: text.length))
        out.append(text)
    }

    /// Relative references become file URLs. A `#fragment` is kept, and a `?query` dropped, as files have none.
    public static func resolve(_ href: String, _ base: URL?) -> URL? {
        if let url = URL(string: href), url.scheme != nil { return url }
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let target = parts.first?.prefix(while: { $0 != "?" }), !target.isEmpty else { return nil }
        // Split before decoding, so an escaped `%23` stays part of the name.
        let path = target.removingPercentEncoding ?? String(target)
        let file = path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : base.map { URL(fileURLWithPath: path, relativeTo: $0).standardizedFileURL }
        guard parts.count > 1, let file, var components = URLComponents(url: file, resolvingAgainstBaseURL: true) else { return file }
        components.fragment = parts[1].removingPercentEncoding ?? String(parts[1])
        return components.url
    }

    private func addAnchor(_ title: String, at location: Int) {
        let base = Self.slug(title)
        var slug = base, n = repeats[base] ?? 0
        while anchors[slug] != nil { n += 1; slug = "\(base)-\(n)" }
        repeats[base] = n
        anchors[slug] = location
    }

    /// Matches GitHub's heading anchors.
    static func slug(_ title: String) -> String {
        String(title.lowercased().compactMap { c -> Character? in
            if c == " " { return "-" }
            return c.isLetter || c.isNumber || c == "-" || c == "_" ? c : nil
        })
    }

    // MARK: HTML (the handful of tags READMEs actually use)

    private static let inlineTags: [String: String] = [
        "b": "strong", "strong": "strong", "i": "em", "em": "em", "code": "code", "kbd": "kbd",
        "del": "del", "s": "del", "sub": "sub", "sup": "sup", "a": "a", "mark": "mark",
    ]

    private struct Tag {
        var name: String, closing: Bool, attributes: [String: String]

        init?(_ raw: String) {
            guard raw.hasPrefix("<"), raw.hasSuffix(">"), !raw.hasPrefix("<!") else { return nil }
            var s = raw.dropFirst().dropLast()
            closing = s.hasPrefix("/")
            if closing { s = s.dropFirst() }
            name = s.prefix { $0.isLetter || $0.isNumber }.lowercased()
            guard !name.isEmpty else { return nil }
            attributes = [:]
            let text = String(s)
            for m in Self.attribute.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let key = Range(m.range(at: 1), in: text) else { continue }
                let value = (2...4).lazy.compactMap { Range(m.range(at: $0), in: text) }.first
                attributes[text[key].lowercased()] = value.map { Renderer.decodeEntities(String(text[$0])) } ?? ""
            }
        }
        private static let attribute = try! NSRegularExpression(pattern: #"([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#)
    }

    private func inlineHTML(_ raw: String, _ stack: inout [(node: StyleNode, extra: Attributes)]) {
        guard let tag = Tag(raw), let (node, extra) = stack.last else { return }
        switch tag.name {
        case "br": append("\u{2028}", node, extra)
        case "img":
            image(tag.attributes["src"] ?? "", alt: tag.attributes["alt"] ?? "",
                  width: tag.attributes["width"].flatMap { Double($0) }.map { CGFloat($0) }, node, extra)
        default:
            guard let mapped = Self.inlineTags[tag.name] else { return }
            if tag.closing {
                if stack.count > 1, node.tag == mapped { stack.removeLast() }
            } else if stack.count < Self.maxDepth {
                let link = mapped == "a" ? linkAttributes(tag.attributes["href"] ?? "") : [:]
                stack.append((node.child(mapped), extra.merging(link) { $1 }))
            }
        }
    }

    // As in browsers, a comment that's never closed runs to the end.
    private static let htmlToken = try! NSRegularExpression(pattern: #"<!--[\s\S]*?(?:-->|\z)|</?[A-Za-z][^>]*>|[^<]+|<"#)

    private func html(_ source: String, _ c: Context) {
        var context = c
        var pending: [(StyleNode) -> Void] = []
        var tag = "p"
        var links: [String] = []
        func flush() {
            guard !pending.isEmpty else { return }
            let content = pending
            pending = []
            leaf(context.node.child(tag), context) { node in content.forEach { $0(node) } }
        }
        var styles: [String] = []
        func resolve(_ node: StyleNode, _ path: [String]) -> StyleNode { path.reduce(node) { $0.child($1) } }

        let ns = source as NSString
        for m in Self.htmlToken.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: m.range)
            let path = styles
            let extra = links.last.map { self.linkAttributes($0) } ?? [:]
            guard token.hasPrefix("<"), token.count > 1 else {
                let text = Self.decodeEntities(token.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                let isBlank = text.isEmpty
                if isBlank && pending.isEmpty { continue }
                let lead = !pending.isEmpty && token.first!.isWhitespace ? " " : ""
                let trail = !isBlank && token.last!.isWhitespace ? " " : ""
                pending.append { self.append(lead + text + trail, resolve($0, path), extra) }
                continue
            }
            guard let t = Tag(token) else { continue }
            switch t.name {
            case "p", "div", "center", "h1", "h2", "h3", "h4", "h5", "h6", "summary", "details", "li", "ul", "ol", "tr", "table":
                flush()
                if t.name.first == "h" || t.name == "summary" {
                    tag = t.closing ? "p" : (t.name == "summary" ? "summary" : t.name)
                }
                if t.closing { context.alignment = c.alignment }
                else if t.name == "center" || t.attributes["align"] == "center" { context.alignment = .center }
                else if t.attributes["align"] == "right" { context.alignment = .right }
            case "br": pending.append { self.append("\u{2028}", $0, [:]) }
            case "hr": flush(); rule(context)
            case "img":
                let width = t.attributes["width"].flatMap { Double($0) }.map { CGFloat($0) }
                pending.append {
                    self.image(t.attributes["src"] ?? "", alt: t.attributes["alt"] ?? "", width: width, resolve($0, path), extra)
                }
            default:
                guard let mapped = Self.inlineTags[t.name] else { continue }
                if t.closing {
                    if styles.last == mapped { styles.removeLast() }
                    if t.name == "a" { _ = links.popLast() }
                } else {
                    if styles.count < Self.maxDepth { styles.append(mapped) }
                    if t.name == "a" { links.append(t.attributes["href"] ?? "") }
                }
            }
        }
        flush()
    }

    private static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", "\u{a0}"),
                ("&copy;", "©"), ("&mdash;", "—"), ("&amp;", "&")]
            .reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}
