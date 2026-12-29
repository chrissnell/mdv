import AppKit
import UniformTypeIdentifiers

enum DefaultHandler {
    static let types: [UTType] = {
        var seen: [UTType] = []
        for ext in ["md", "markdown", "mdown", "mkd"] {
            if let t = UTType(filenameExtension: ext), !t.isDynamic, !seen.contains(t) { seen.append(t) }
        }
        return seen
    }()

    static func register(_ done: @escaping (Error?) -> Void) {
        UserDefaults.standard.set(true, forKey: "didRegister")
        let group = DispatchGroup()
        var failure: Error?
        for type in types {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
                DispatchQueue.main.async { failure = failure ?? error; group.leave() }
            }
        }
        group.notify(queue: .main) { done(failure) }
    }

    private static var isDefault: Bool {
        types.first.flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    /// Offers once, and only when installed, so either answer sticks.
    static func offerOnFirstLaunch(in window: NSWindow) {
        guard !UserDefaults.standard.bool(forKey: "didRegister"), !isDefault,
              Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Applications" else { return }
        UserDefaults.standard.set(true, forKey: "didRegister")
        let alert = NSAlert()
        alert.messageText = "Open Markdown files with mdv?"
        alert.informativeText = "You can change this later with mdv → Make Default Markdown Viewer."
        alert.addButton(withTitle: "Make Default")
        alert.addButton(withTitle: "Not Now")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            register { error in if let error { NSAlert(error: error).runModal() } }
        }
    }
}
