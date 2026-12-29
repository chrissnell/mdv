import AppKit

/// Covers an image's placeholder box; clicking it loads the image.
final class ImageButton: NSButton {
    private(set) var attachment: ImageAttachment?
    private let load: (ImageAttachment) -> Void

    init(_ load: @escaping (ImageAttachment) -> Void) {
        self.load = load
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageLeading
        imageHugsTitle = true
        lineBreakMode = .byTruncatingTail
        target = self
        action = #selector(click)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ attachment: ImageAttachment) {
        self.attachment = attachment
        let (label, symbol) = switch attachment.placeholder {
        case .loading: ("Loading…", "photo")
        case .failed: ("Couldn’t load. Retry", "arrow.clockwise")
        default: ("Load image", "photo")
        }
        let color = attachment.style.color
        attributedTitle = NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: color])
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        contentTintColor = color
        isEnabled = attachment.placeholder != .loading
        toolTip = attachment.url.absoluteString     // so it's clear who would be contacted
        setAccessibilityLabel("\(label): \(attachment.url.absoluteString)")
    }

    @objc private func click() { if let attachment { load(attachment) } }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
