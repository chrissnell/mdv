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

    /// Claims markdown files once, and only when installed, so a later change of heart sticks.
    static func registerOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: "didRegister"),
              Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Applications" else { return }
        register { _ in }
    }
}
