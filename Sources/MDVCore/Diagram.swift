import AppKit

/// A Mermaid diagram and the colours to draw it in.
public struct Diagram: Hashable {
    let source: String
    let theme: [String: String]

    init(source: String, theme: [String: String]) { self.source = source; self.theme = theme }

    /// Takes Mermaid's palette from the page, so diagrams suit every theme.
    static func theme(for body: Style, link: NSColor) -> [String: String] {
        let background = body.background ?? .textBackgroundColor, text = body.color
        func mix(_ color: NSColor, _ amount: CGFloat) -> String {
            hex(background.usingColorSpace(.sRGB)?.blended(withFraction: amount, of: color.usingColorSpace(.sRGB) ?? color) ?? background)
        }
        return [
            "background": hex(background), "textColor": hex(text), "titleColor": hex(text),
            "primaryColor": mix(link, 0.12), "primaryBorderColor": mix(link, 0.6), "primaryTextColor": hex(text),
            "nodeBorder": mix(link, 0.6), "lineColor": mix(text, 0.6), "edgeLabelBackground": hex(background),
            "clusterBkg": mix(text, 0.04), "clusterBorder": mix(text, 0.25),
            "fontFamily": body.fontFamily.joined(separator: ", "),
        ]
    }

    private static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#808080" }
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5))
    }
}

/// What to show for a diagram.
public enum Drawing {
    case image(NSImage)
    /// Not drawn yet. The stand-in, usually the previous drawing, holds its place.
    case pending(NSImage)
    /// Can't be drawn, so shows as code.
    case source

    /// Empty space, by default roughly the height of a small diagram.
    static func blank(_ size: NSSize = NSSize(width: 400, height: 200)) -> NSImage {
        NSImage(size: size, flipped: false) { _ in true }
    }
}

/// A drawn diagram that shrinks to fit its column.
final class DiagramAttachment: NSTextAttachment {
    let background: NSColor

    init(_ image: NSImage, background: NSColor) {
        self.background = background
        super.init(data: nil, ofType: nil)
        self.image = image
    }
    required init?(coder: NSCoder) { nil }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment line: NSRect,
                                   glyphPosition: NSPoint, characterIndex: Int) -> NSRect {
        guard let size = image?.size, size.width > 0 else { return .zero }
        // The line includes the container's padding, and TextKit clips whatever runs into it.
        let room = line.width - 2 * (textContainer?.lineFragmentPadding ?? 0)
        let width = min(size.width, max(1, room))
        return NSRect(x: 0, y: 0, width: width, height: size.height * width / size.width)
    }
}

/// Draws diagrams in the sandboxed `mdv-mermaid` helper, a fresh process for each.
enum DiagramLoader {
    static let maxSource = 50_000           // the helper refuses more
    private static let maxBytes = 50 << 20
    private static let timeout = 5.0
    static var helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("mdv-mermaid")
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Calls back on the main queue, with nil if the diagram can't be drawn. Skipped if no longer wanted by its turn.
    static func load(_ diagram: Diagram, wanted: @escaping () -> Bool, _ done: @escaping (NSImage?) -> Void) {
        queue.addOperation {
            let image = DispatchQueue.main.sync(execute: wanted) ? draw(diagram) : nil
            DispatchQueue.main.async { done(image) }
        }
    }

    static func draw(_ diagram: Diagram) -> NSImage? {
        guard diagram.source.utf8.count <= maxSource, let helper,
              let theme = try? JSONEncoder().encode(diagram.theme) else { return nil }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = helper
        process.arguments = [String(decoding: theme, as: UTF8.self)]
        process.environment = [:]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let kill = DispatchWorkItem { if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        defer { kill.cancel() }

        // If the helper dies first, writing should fail rather than raise SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? input.fileHandleForWriting.write(contentsOf: Data(diagram.source.utf8))
        try? input.fileHandleForWriting.close()
        var png = Data()
        while let chunk = try? output.fileHandleForReading.read(upToCount: 1 << 16), !chunk.isEmpty {
            png.append(chunk)
            if png.count > maxBytes { kill.perform(); break }
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0, png.count <= maxBytes else { return nil }
        let image = ImageLoader.decode(png)
        image?.accessibilityDescription = "Diagram"
        return image
    }
}

/// Shows a diagram at full size, with pinch to zoom.
final class DiagramWindow: NSWindow {
    private static var open: Set<DiagramWindow> = []

    static func show(_ diagram: DiagramAttachment, over parent: NSWindow?) {
        guard let image = diagram.image, let screen = parent?.screen ?? .main else { return }
        let room = screen.visibleFrame.size, scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        let size = NSSize(width: min(max(image.size.width + scroller, 320), room.width * 0.9),
                          height: min(max(image.size.height + scroller, 240), room.height * 0.85))
        let window = DiagramWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = "Diagram"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.appearance = parent?.effectiveAppearance
        window.tabbingMode = .disallowed

        let view = NSImageView(frame: NSRect(origin: .zero, size: image.size))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
        scroll.contentView = CenteringClipView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 6
        scroll.backgroundColor = diagram.background
        window.contentView = scroll
        view.scroll(NSPoint(x: 0, y: image.size.height))
        window.center()
        open.insert(window)
        window.makeKeyAndOrderFront(nil)
    }

    override func close() { super.close(); Self.open.remove(self) }
    override func cancelOperation(_ sender: Any?) { close() }
}

/// Keeps content smaller than the window in its middle.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView?.frame else { return rect }
        if rect.width > document.width { rect.origin.x = (document.width - rect.width) / 2 }
        if rect.height > document.height { rect.origin.y = (document.height - rect.height) / 2 }
        return rect
    }
}
