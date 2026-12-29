import AppKit
import MDVCore
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var windows: [DocumentWindow] = []
    private var themeWatchers: [URL: FileWatcher] = [:]
    private var themeName = Themes.current
    private var css = ""
    private var scale: CGFloat = {
        let s = UserDefaults.standard.double(forKey: "scale")
        return s > 0 ? min(3, max(0.5, s)) : 1
    }()

    // MARK: Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build(delegate: self)
        loadTheme()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `mdv --theme x` writes our defaults from another process.
        UserDefaults.standard.addObserver(self, forKeyPath: "theme", options: [], context: nil)
        NSApp.activate()
        if windows.isEmpty { openDocument(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if let window = self.windows.first?.window { DefaultHandler.offerOnFirstLaunch(in: window) }
        }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { if Themes.current != self.themeName { self.loadTheme() } }
    }

    func applicationWillTerminate(_ notification: Notification) { windows.forEach { $0.deleteIfPiped() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func application(_ app: NSApplication, open urls: [URL]) { urls.forEach(open) }

    // MARK: Documents

    private func open(_ url: URL) {
        let url = url.standardizedFileURL
        if let existing = windows.first(where: { $0.url == url }) {
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        do {
            let document = try DocumentWindow(url: url, css: css, scale: scale, loadsRemoteImages: loadsRemoteImages)
            document.view.openLink = { [weak self] in self?.follow($0) }
            document.onClose = { [weak self] closed in self?.windows.removeAll { $0 === closed } }
            if ProcessInfo.processInfo.environment["MDV_TIMING"] != nil {
                document.view.onFirstDraw = { Timing.report("first draw") }
            }
            windows.append(document)
            document.window?.makeKeyAndOrderFront(nil)
            if !DocumentWindow.isPiped(url) { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func follow(_ url: URL) {
        guard url.isFileURL else {
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
            return
        }
        let file = URL(fileURLWithPath: url.path)
        if ["md", "markdown", "mdown", "mkd"].contains(file.pathExtension.lowercased()) {
            open(file)
            if let anchor = url.fragment { windows.first { $0.url == file.standardizedFileURL }?.view.scroll(toAnchor: anchor) }
        } else {
            // A document shouldn't be able to launch things; show the file instead.
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = DefaultHandler.types + [.plainText]
        panel.begin { response in
            if response == .OK { panel.urls.forEach(self.open) }
            else if self.windows.isEmpty { NSApp.terminate(nil) }
        }
    }

    @objc func openRecent(_ sender: NSMenuItem) { (sender.representedObject as? URL).map(open) }

    @objc func makeDefault(_ sender: Any?) {
        DefaultHandler.register { error in if let error { NSAlert(error: error).runModal() } }
    }

    // MARK: Appearance

    private func loadTheme() {
        themeName = Themes.current
        applyTheme()
    }

    private func applyTheme() {
        css = Themes.css(themeName)
        // Imported themes count too, and an edit can change which those are.
        let files = Themes.files(themeName)
        themeWatchers = themeWatchers.filter { files.contains($0.key) }
        for file in files where themeWatchers[file] == nil {
            themeWatchers[file] = FileWatcher(file) { [weak self] in self?.applyTheme() }
        }
        windows.forEach { $0.view.css = css }
    }

    @objc func selectTheme(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.title, forKey: "theme")
        loadTheme()
    }

    @objc func showThemes(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: Themes.userDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Themes.userDirectory)
    }

    @objc func zoomIn(_ sender: Any?) { zoom(scale * 1.1) }
    @objc func zoomOut(_ sender: Any?) { zoom(scale / 1.1) }
    @objc func zoomReset(_ sender: Any?) { zoom(1) }

    private func zoom(_ value: CGFloat) {
        scale = min(3, max(0.5, value))
        UserDefaults.standard.set(Double(scale), forKey: "scale")
        windows.forEach { $0.view.scale = scale }
    }

    // MARK: Remote images

    private var loadsRemoteImages: Bool { UserDefaults.standard.bool(forKey: "loadRemoteImages") }

    @objc func toggleRemoteImages(_ sender: Any?) {
        UserDefaults.standard.set(!loadsRemoteImages, forKey: "loadRemoteImages")
        windows.forEach { $0.view.loadsRemoteImages = loadsRemoteImages }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleRemoteImages) { item.state = loadsRemoteImages ? .on : .off }
        return true
    }

    // MARK: Dynamic menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu.title == "Theme" {
            for name in Themes.names() {
                menu.addItem(withTitle: name, action: #selector(selectTheme), keyEquivalent: "").state = name == themeName ? .on : .off
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Show Themes Folder", action: #selector(showThemes), keyEquivalent: "")
        } else {
            for url in NSDocumentController.shared.recentDocumentURLs {
                let item = menu.addItem(withTitle: url.lastPathComponent, action: #selector(openRecent), keyEquivalent: "")
                item.representedObject = url
                item.toolTip = url.path
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments), keyEquivalent: "")
                .target = NSDocumentController.shared
        }
    }
}
