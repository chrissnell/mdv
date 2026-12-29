import AppKit

extension NSAttributedString.Key {
    /// Spans a code block; the value is a `CodeBlock`.
    static let codeBlock = NSAttributedString.Key("mdv.codeBlock")
}

final class CodeBlock: NSObject {
    let code: String, block: NSTextBlock, color: NSColor, background: NSColor
    init(code: String, block: NSTextBlock, color: NSColor, background: NSColor) {
        self.code = code; self.block = block; self.color = color; self.background = background
    }
}

/// The copy icon in a code block's corner. Turns into a tick for a moment once used.
final class CopyButton: NSButton {
    static let side: CGFloat = 26
    static var pasteboard = NSPasteboard.general     // swapped out by tests
    private(set) var codeBlock: CodeBlock?
    private var hovering = false { didSet { needsDisplay = true } }
    private var reset: DispatchWorkItem?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isBordered = false
        imagePosition = .imageOnly
        title = ""
        target = self
        action = #selector(copyCode)
        toolTip = "Copy code"
        setAccessibilityLabel("Copy code")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }

    func show(_ block: CodeBlock) {
        guard block !== codeBlock else { return }
        codeBlock = block
        reset?.cancel()
        setSymbol("square.on.square")
    }

    private func setSymbol(_ name: String) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        contentTintColor = codeBlock?.color
    }

    @objc private func copyCode() {
        guard let code = codeBlock?.code else { return }
        Self.pasteboard.clearContents()
        Self.pasteboard.setString(code, forType: .string)
        setSymbol("checkmark")
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        reset?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.setSymbol("square.on.square") }
        reset = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        // Opaque, so a long first line doesn't show through the icon.
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        codeBlock?.background.setFill()
        shape.fill()
        if hovering {
            codeBlock?.color.withAlphaComponent(0.18).setFill()
            shape.fill()
        }
        super.draw(dirtyRect)
    }
}
