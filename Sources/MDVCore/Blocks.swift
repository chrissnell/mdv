import AppKit

/// Paints a CSS box: fill, per-side borders, rounded corners.
private func drawBox(_ s: Style, in rect: NSRect) {
    let b = s.borderWidth
    let uniform = b.top > 0 && b.top == b.right && b.right == b.bottom && b.bottom == b.left
    let inset = uniform ? b.top / 2 : 0
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: s.radius, yRadius: s.radius)
    if let fill = s.background { fill.setFill(); path.fill() }
    guard let color = s.borderColor else { return }
    if uniform {
        color.setStroke(); path.lineWidth = b.top; path.stroke()
        return
    }
    guard !b.isZero else { return }
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    color.setFill()
    // Text views are flipped, so minY is the top edge.
    NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: b.top).fill()
    NSRect(x: rect.minX, y: rect.maxY - b.bottom, width: rect.width, height: b.bottom).fill()
    NSRect(x: rect.minX, y: rect.minY, width: b.left, height: rect.height).fill()
    NSRect(x: rect.maxX - b.right, y: rect.minY, width: b.right, height: rect.height).fill()
    NSGraphicsContext.restoreGraphicsState()
}

private func configure(_ block: NSTextBlock, _ s: Style) {
    let edges: [(NSRectEdge, KeyPath<Edges, CGFloat>)] =
        [(.minX, \.left), (.maxX, \.right), (.minY, \.top), (.maxY, \.bottom)]
    for (edge, side) in edges {
        block.setWidth(s.padding[keyPath: side], type: .absoluteValueType, for: .padding, edge: edge)
        block.setWidth(s.borderWidth[keyPath: side], type: .absoluteValueType, for: .border, edge: edge)
    }
}

final class BoxBlock: NSTextBlock {
    private let style: Style

    init(_ style: Style, top: CGFloat, left: CGFloat) {
        self.style = style
        super.init()
        configure(self, style)
        setValue(100, type: .percentageValueType, for: .width)   // collapses to zero width otherwise
        setWidth(top, type: .absoluteValueType, for: .margin, edge: .minY)
        setWidth(left, type: .absoluteValueType, for: .margin, edge: .minX)
    }
    required init?(coder: NSCoder) { style = Style(); super.init(coder: coder) }
    // Immutable once built; sharing also keeps block identity, which groups its paragraphs.
    override func copy(with zone: NSZone? = nil) -> Any { self }

    override func drawBackground(withFrame frame: NSRect, in view: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {
        // The frame includes margins.
        let left = width(for: .margin, edge: .minX), top = width(for: .margin, edge: .minY)
        drawBox(style, in: NSRect(x: frame.minX + left, y: frame.minY + top,
                                  width: frame.width - left, height: frame.height - top))
    }
}

final class CellBlock: NSTextTableBlock {
    private let style: Style

    init(_ style: Style, table: NSTextTable, row: Int, column: Int) {
        self.style = style
        super.init(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
        configure(self, style)
        verticalAlignment = .middleAlignment
    }
    required init?(coder: NSCoder) { style = Style(); super.init(coder: coder) }
    override func copy(with zone: NSZone? = nil) -> Any { self }

    override func drawBackground(withFrame frame: NSRect, in view: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {
        drawBox(style, in: frame)
    }
}

/// An image that shrinks to fit its column.
final class ImageAttachment: NSTextAttachment {
    /// Why a grey box stands in for the image.
    enum Placeholder { case blocked, loading, failed }

    let url: URL
    let width: CGFloat?
    let style: Style                // of the placeholder
    var location = 0                // in the text, once shown
    var placeholder: Placeholder? {
        didSet { if (placeholder == nil) != (oldValue == nil) { image = placeholder == nil ? Self.blank : box() } }
    }

    init(url: URL, width: CGFloat?, style: Style) {
        self.url = url; self.width = width; self.style = style
        super.init(data: nil, ofType: nil)
        image = Self.blank
    }
    required init?(coder: NSCoder) { nil }

    private static let blank = NSImage(size: NSSize(width: 1, height: 1))

    private func box() -> NSImage {
        let size = NSSize(width: min(400, max(150, width ?? 0)), height: 40)
        return NSImage(size: size, flipped: true) { [style] rect in drawBox(style, in: rect); return true }
    }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment line: NSRect,
                                   glyphPosition: NSPoint, characterIndex: Int) -> NSRect {
        guard let size = image?.size, size.width > 0 else { return .zero }
        if placeholder != nil { return NSRect(x: 0, y: 0, width: min(size.width, max(1, line.width)), height: size.height) }
        let w = min(width ?? size.width, max(1, line.width))
        return NSRect(x: 0, y: 0, width: w, height: size.height * w / size.width)
    }
}

extension NSAttributedString.Key {
    /// Marks inline code; the value is a `ChipStyle`.
    static let chip = NSAttributedString.Key("mdv.chip")
}

final class ChipStyle: NSObject {
    let style: Style, font: NSFont
    init(_ style: Style, font: NSFont) { self.style = style; self.font = font }
}

/// Draws inline-code backgrounds as rounded chips hugging the glyphs rather than the full line box.
final class ChipLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var onLayout: (() -> Void)?

    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor container: NSTextContainer?, atEnd: Bool) {
        onLayout?()
    }

    /// Short code stays whole; longer code breaks at its spaces, if it has any.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt index: Int) -> Bool {
        guard let storage = textStorage, index > 0, index < storage.length else { return true }
        var run = NSRange()
        guard storage.attribute(.chip, at: index, longestEffectiveRange: &run, in: NSRange(location: 0, length: storage.length)) != nil,
              run.location < index else { return true }
        let text = storage.mutableString
        if run.length <= 24 { return false }
        return text.character(at: index - 1) == 32 || text.range(of: " ", range: run).location == NSNotFound
    }

    override func fillBackgroundRectArray(_ rects: UnsafePointer<NSRect>, count: Int,
                                          forCharacterRange range: NSRange, color: NSColor) {
        // Selection is painted through here too; only intercept the chip's own fill.
        guard let storage = textStorage, range.location < storage.length,
              let chip = storage.attribute(.chip, at: range.location, effectiveRange: nil) as? ChipStyle,
              color == chip.style.background else {
            return super.fillBackgroundRectArray(rects, count: count, forCharacterRange: range, color: color)
        }
        let origin = firstTextView?.textContainerOrigin ?? .zero
        for rect in chipRects(chip, forCharacterRange: range) {
            drawBox(chip.style, in: rect.offsetBy(dx: origin.x, dy: origin.y))
        }
    }

    /// One rect per line, measured from the glyphs. The rects TextKit supplies for wrapped
    /// text run out to the container's edge, which would fill a list's gutter.
    func chipRects(_ chip: ChipStyle, forCharacterRange range: NSRange) -> [NSRect] {
        guard let string = textStorage?.mutableString else { return [] }
        let padding = chip.style.padding, font = chip.font
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rects: [NSRect] = []
        enumerateLineFragments(forGlyphRange: glyphs) { line, used, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            var end = NSMaxRange(part)
            let wraps = end < NSMaxRange(glyphs)
            // A space swallowed by the line break shouldn't widen the chip.
            while wraps, end > part.location + 1, string.character(at: self.characterIndexForGlyph(at: end - 1)) == 32 { end -= 1 }
            guard end > part.location else { return }

            let start = self.location(forGlyphAt: part.location)
            let left = line.minX + start.x - padding.left
            var right = end < NSMaxRange(lineGlyphs) ? line.minX + self.location(forGlyphAt: end).x : used.maxX
            if wraps {
                // Neither the next glyph nor the used rect is reliable at a line break.
                let advance = font.advancement(forCGGlyph: self.cgGlyph(at: end - 1)).width
                right = line.minX + self.location(forGlyphAt: end - 1).x + advance + padding.right
            }
            let baseline = line.minY + start.y
            let top = baseline - font.ascender - padding.top
            rects.append(NSRect(x: left, y: top, width: right - left,
                                height: baseline - font.descender + padding.bottom - top))
        }
        return rects
    }
}
