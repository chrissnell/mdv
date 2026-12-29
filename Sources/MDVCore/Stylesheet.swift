import AppKit

public struct Edges: Equatable {
    public var top: CGFloat = 0, right: CGFloat = 0, bottom: CGFloat = 0, left: CGFloat = 0
    var isZero: Bool { top == 0 && right == 0 && bottom == 0 && left == 0 }
}

public struct Style {
    // Inherited
    public var color: NSColor = .textColor
    public var fontFamily: [String] = ["system-ui"]
    public var fontSize: CGFloat = 15
    public var fontWeight: CGFloat = 400
    public var italic = false
    public var lineHeight: CGFloat = 1.5
    public var letterSpacing: CGFloat = 0
    public var textAlign: NSTextAlignment = .natural
    // Not inherited
    public var background: NSColor?
    public var margin = Edges()
    public var padding = Edges()
    public var borderWidth = Edges()
    public var borderColor: NSColor?
    public var radius: CGFloat = 0
    public var underline = false
    public var strikethrough = false
    public var maxWidth: CGFloat?

    /// Needs its own drawn box, as opposed to plain paragraph spacing.
    var isBox: Bool { background != nil || !padding.isZero || !borderWidth.isZero }

    func inherited() -> Style {
        var s = Style()
        s.color = color; s.fontFamily = fontFamily; s.fontSize = fontSize
        s.fontWeight = fontWeight; s.italic = italic; s.lineHeight = lineHeight
        s.letterSpacing = letterSpacing; s.textAlign = textAlign
        return s
    }
}

/// A CSS subset: tag/.class selectors with descendants, custom properties,
/// and `@media (prefers-color-scheme: …)`.
public final class Stylesheet {
    struct Compound { var tag: String?; var cls: String? }
    struct Rule { var selector: [Compound]; var specificity: Int; var decls: [(String, String)] }

    private(set) var rules: [Rule] = []
    private(set) var variables: [String: String] = [:]
    let dark: Bool
    let scale: CGFloat

    /// Sources cascade in order; later ones win at equal specificity.
    public init(_ sources: [String], dark: Bool, scale: CGFloat = 1) {
        self.dark = dark
        self.scale = scale
        for source in sources {
            var parser = CSSParser(source, dark: dark)
            parser.parse { selectors, decls in self.add(selectors, decls) }
        }
    }

    private func add(_ selectors: String, _ decls: [(String, String)]) {
        for selector in selectors.split(separator: ",") {
            let text = selector.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if text == ":root" || text == "html" {
                for (k, v) in decls where k.hasPrefix("--") { variables[k] = v }
            }
            guard let compounds = Self.parseSelector(text) else { continue }
            let specificity = compounds.reduce(0) { $0 + ($1.tag == nil ? 0 : 1) + ($1.cls == nil ? 0 : 10) }
            rules.append(Rule(selector: compounds, specificity: specificity,
                              decls: decls.filter { !$0.0.hasPrefix("--") }))
        }
    }

    private static func parseSelector(_ text: String) -> [Compound]? {
        var result: [Compound] = []
        for part in text.replacingOccurrences(of: ">", with: " ").split(whereSeparator: \.isWhitespace) {
            var s = part.replacingOccurrences(of: ":nth-child(even)", with: ".even")
            if s == ":root" || s == "html" { s = "body" }
            if s.contains(where: { ":[#+~".contains($0) }) { return nil }
            let bits = s.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard bits.count <= 2 else { return nil }
            let tag = bits[0].isEmpty || bits[0] == "*" ? nil : bits[0]
            result.append(Compound(tag: tag, cls: bits.count == 2 ? bits[1] : nil))
        }
        return result.isEmpty ? nil : result
    }

    func compute(for node: StyleNode) -> Style {
        var matched: [(Int, Int, Rule)] = []
        for (i, rule) in rules.enumerated() where Self.matches(rule.selector, node) {
            matched.append((rule.specificity, i, rule))
        }
        matched.sort { ($0.0, $0.1) < ($1.0, $1.1) }
        let decls = matched.flatMap { $0.2.decls }.map { ($0.0, substitute($0.1)) }

        let parent = node.parent?.style
        var style = parent?.inherited() ?? Style()
        if parent == nil { style.fontSize *= scale }
        let parentSize = style.fontSize
        // `em` lengths depend on the element's own font size, so settle that first.
        for (key, value) in decls where key == "font-size" {
            if let v = length(value, em: parentSize, node: node) { style.fontSize = max(1, v) }
        }
        for (key, value) in decls where key != "font-size" { apply(key, value, to: &style, node: node) }
        return style
    }

    private static func matches(_ selector: [Compound], _ node: StyleNode) -> Bool {
        func hit(_ c: Compound, _ n: StyleNode) -> Bool {
            (c.tag == nil || c.tag == n.tag) && (c.cls == nil || c.cls == n.cls)
        }
        guard let last = selector.last, hit(last, node) else { return false }
        var ancestor = node.parent
        for compound in selector.dropLast().reversed() {
            while let a = ancestor, !hit(compound, a) { ancestor = a.parent }
            guard let a = ancestor else { return false }
            ancestor = a.parent
        }
        return true
    }

    private func substitute(_ value: String, depth: Int = 0) -> String {
        guard depth < 8, let start = value.range(of: "var(") else { return value }
        var level = 1
        var end = start.upperBound
        while end < value.endIndex {
            if value[end] == "(" { level += 1 } else if value[end] == ")" { level -= 1 }
            if level == 0 { break }
            end = value.index(after: end)
        }
        guard end < value.endIndex else { return value }
        let args = value[start.upperBound..<end].split(separator: ",", maxSplits: 1)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let replacement = args.first.flatMap { variables[$0] } ?? (args.count > 1 ? args[1] : "")
        let next = value[..<start.lowerBound] + replacement + value[value.index(after: end)...]
        return substitute(String(next), depth: depth + 1)
    }

    // MARK: Declarations

    private func apply(_ key: String, _ value: String, to s: inout Style, node: StyleNode) {
        let em = s.fontSize
        func len(_ v: String) -> CGFloat? { length(v, em: em, node: node) }

        switch key {
        case "color": if let c = CSSColor.parse(value) { s.color = c }
        case "background", "background-color":
            if value == "none" { s.background = nil }
            else if let c = CSSColor.parse(value) { s.background = c.alphaComponent == 0 ? nil : c }
        case "font-family":
            s.fontFamily = value.split(separator: ",").map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'"))
            }
        case "font-weight":
            switch value {
            case "normal": s.fontWeight = 400
            case "bold": s.fontWeight = 700
            case "bolder": s.fontWeight = min(900, s.fontWeight + 300)
            case "lighter": s.fontWeight = max(100, s.fontWeight - 300)
            default: if let v = Double(value) { s.fontWeight = v }
            }
        case "font-style": s.italic = value == "italic" || value == "oblique"
        case "line-height":
            if let v = Double(value) { s.lineHeight = v }
            else if value == "normal" { s.lineHeight = 1.2 }
            else if let v = len(value) { s.lineHeight = v / em }
        case "letter-spacing": s.letterSpacing = value == "normal" ? 0 : len(value) ?? s.letterSpacing
        case "text-align":
            s.textAlign = ["left": .left, "center": .center, "right": .right, "justify": .justified][value] ?? .natural
        case "text-decoration", "text-decoration-line":
            s.underline = value.contains("underline")
            s.strikethrough = value.contains("line-through")
        case "max-width": s.maxWidth = value == "none" ? nil : len(value)
        case "border-radius": if let v = CSSParser.words(value).first.flatMap(len) { s.radius = v }
        case "margin": edges(value, len, &s.margin)
        case "padding": edges(value, len, &s.padding)
        case "border-width": edges(value, len, &s.borderWidth)
        case "border-color": s.borderColor = CSSColor.parse(value) ?? s.borderColor
        case "border": border(value, len, [\.top, \.right, \.bottom, \.left], &s)
        default:
            let parts = key.split(separator: "-")
            guard parts.count == 2 else { return }
            let sides: [Substring: WritableKeyPath<Edges, CGFloat>] =
                ["top": \.top, "right": \.right, "bottom": \.bottom, "left": \.left]
            guard let side = sides[parts[1]] else { return }
            switch parts[0] {
            case "margin": if let v = len(value) { s.margin[keyPath: side] = v }
            case "padding": if let v = len(value) { s.padding[keyPath: side] = v }
            case "border": border(value, len, [side], &s)
            default: break
            }
        }
    }

    private func edges(_ value: String, _ len: (String) -> CGFloat?, _ out: inout Edges) {
        let v = CSSParser.words(value).map { $0 == "auto" ? 0 : len($0) }
        guard !v.contains(where: { $0 == nil }), (1...4).contains(v.count) else { return }
        let n = v.map { $0! }
        let right = n.count > 1 ? n[1] : n[0]
        out = Edges(top: n[0], right: right, bottom: n.count > 2 ? n[2] : n[0], left: n.count > 3 ? n[3] : right)
    }

    private func border(_ value: String, _ len: (String) -> CGFloat?,
                        _ sides: [WritableKeyPath<Edges, CGFloat>], _ s: inout Style) {
        var width: CGFloat = 0
        for word in CSSParser.words(value) where word != "none" {
            if let v = len(word) { width = v }
            else if let c = CSSColor.parse(word) { s.borderColor = c }
        }
        for side in sides { s.borderWidth[keyPath: side] = width }
    }

    private func length(_ text: String, em: CGFloat, node: StyleNode) -> CGFloat? {
        func number(_ suffix: String) -> CGFloat? {
            text.hasSuffix(suffix) ? Double(text.dropLast(suffix.count)).map { CGFloat($0) } : nil
        }
        if text == "0" { return 0 }
        if let v = number("rem") { return v * (node.root === node ? 15 * scale : node.root.style.fontSize) }
        if let v = number("em") { return v * em }
        if let v = number("px") { return v * scale }
        if let v = number("pt") { return v * scale * 4 / 3 }
        if let v = number("ch") { return v * em * 0.5 }
        if let v = number("%") { return v / 100 * em }
        return nil
    }
}

/// An element in the document's style tree. Children are memoized by tag and class,
/// so each distinct context is matched against the stylesheet only once.
public final class StyleNode {
    let tag: String
    let cls: String?
    let parent: StyleNode?
    let sheet: Stylesheet
    private var children: [String: StyleNode] = [:]

    public private(set) lazy var style: Style = sheet.compute(for: self)
    lazy var font: NSFont = FontResolver.font(for: style)
    /// Extra leading needed to reach the CSS line height.
    lazy var lineSpacing: CGFloat = max(0, style.lineHeight * style.fontSize - FontResolver.lineHeight(font))
    lazy var attributes: [NSAttributedString.Key: Any] = {
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: style.color]
        if style.letterSpacing != 0 { a[.kern] = style.letterSpacing }
        if style.underline {
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            a[.underlineColor] = style.color.withAlphaComponent(style.color.alphaComponent * 0.4)
        }
        if tag == "sup" { a[.baselineOffset] = style.fontSize * 0.42 }
        if tag == "sub" { a[.baselineOffset] = style.fontSize * -0.2 }
        if style.strikethrough { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }()

    init(_ tag: String, cls: String? = nil, parent: StyleNode?, sheet: Stylesheet) {
        self.tag = tag; self.cls = cls; self.parent = parent; self.sheet = sheet
    }

    public static func body(_ sheet: Stylesheet) -> StyleNode { StyleNode("body", parent: nil, sheet: sheet) }

    var root: StyleNode { var n = self; while let p = n.parent { n = p }; return n }

    func child(_ tag: String, _ cls: String? = nil) -> StyleNode {
        let key = cls.map { tag + "." + $0 } ?? tag
        if let c = children[key] { return c }
        let c = StyleNode(tag, cls: cls, parent: self, sheet: sheet)
        children[key] = c
        return c
    }
}

enum FontResolver {
    // Not shared: large documents render off the main thread. Called once per distinct style.
    static func lineHeight(_ font: NSFont) -> CGFloat { NSLayoutManager().defaultLineHeight(for: font) }

    static func font(for s: Style) -> NSFont {
        let size = s.fontSize, weight = nsWeight(s.fontWeight)
        var font: NSFont?
        for family in s.fontFamily {
            switch family.lowercased() {
            case "system-ui", "-apple-system", "sans-serif", "ui-sans-serif", "blinkmacsystemfont":
                font = .systemFont(ofSize: size, weight: weight)
            case "ui-monospace", "monospace":
                font = .monospacedSystemFont(ofSize: size, weight: weight)
            case "ui-serif", "serif": font = designed(.serif, size, weight)
            case "ui-rounded": font = designed(.rounded, size, weight)
            default:
                let d = NSFontDescriptor(fontAttributes: [
                    .family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight],
                ])
                if let f = NSFont(descriptor: d, size: size),
                   f.familyName?.caseInsensitiveCompare(family) == .orderedSame { font = f }
            }
            if font != nil { break }
        }
        let base = font ?? .systemFont(ofSize: size, weight: weight)
        guard s.italic else { return base }
        let traits = base.fontDescriptor.symbolicTraits.union(.italic)
        return NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits), size: size) ?? base
    }

    private static func designed(_ design: NSFontDescriptor.SystemDesign, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont? {
        NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(design)
            .flatMap { NSFont(descriptor: $0, size: size) }
    }

    private static func nsWeight(_ w: CGFloat) -> NSFont.Weight {
        switch w {
        case ..<150: return .ultraLight
        case ..<250: return .thin
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }
}
