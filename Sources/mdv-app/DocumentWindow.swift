import AppKit
import MDVCore

final class DocumentWindow: NSWindowController, NSWindowDelegate {
    let url: URL
    let view: MarkdownView
    var onClose: ((DocumentWindow) -> Void)?
    private var watcher: FileWatcher?

    private static var cascade = NSPoint.zero

    init(url: URL, css: String, scale: CGFloat, loadsRemoteImages: Bool) throws {
        self.url = url
        let markdown = try Self.read(url)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 900),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 860, height: 900))
        super.init(window: window)

        window.delegate = self
        window.isRestorable = false
        window.title = url.lastPathComponent
        window.representedURL = url
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 360, height: 240)
        window.tabbingIdentifier = "mdv"
        if !window.setFrameUsingName("document") { window.center() }
        window.setFrameAutosaveName("document")
        Self.cascade = window.cascadeTopLeft(from: Self.cascade)

        view.onRender = { [weak window] body in window?.backgroundColor = body.background ?? .textBackgroundColor }
        view.css = css
        view.scale = scale
        view.loadsRemoteImages = loadsRemoteImages
        window.contentView = view
        view.load(markdown, baseURL: url)
        window.makeFirstResponder(view.textView)
        watcher = FileWatcher(url) { [weak self] in self?.reload() }
    }
    required init?(coder: NSCoder) { nil }

    private static func read(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func reload(evenIfEmpty: Bool = false) {
        guard let text = try? Self.read(url) else { return }
        // Some editors empty a file before writing it. Showing that would lose the reader's place.
        if text.isEmpty, !evenIfEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.reload(evenIfEmpty: true) }
            return
        }
        view.load(text, baseURL: url)
    }

    @objc func printDocument(_ sender: Any?) {
        guard let window else { return }
        view.printOperation().runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    @objc func revealInFinder(_ sender: Any?) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func windowWillClose(_ notification: Notification) {
        deleteIfPiped()
        onClose?(self)
    }

    /// Whether this is input the `mdv` command copied to a temporary file.
    static func isPiped(_ url: URL) -> Bool {
        let folder = url.standardizedFileURL.deletingLastPathComponent()
        return url.lastPathComponent == "stdin.md" && folder.lastPathComponent.hasPrefix("mdv.")
            && folder.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.standardizedFileURL.path
    }

    func deleteIfPiped() {
        if Self.isPiped(url) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }
}
