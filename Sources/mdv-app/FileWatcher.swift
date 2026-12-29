import Foundation

/// Calls back when a file's contents change, surviving editors that save by replacing it.
final class FileWatcher {
    private let url: URL
    private let handler: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var waitingSince: DispatchTime?

    init(_ url: URL, handler: @escaping () -> Void) {
        self.url = url
        self.handler = handler
        watch()
    }

    deinit { source?.cancel(); pending?.cancel() }

    /// Returns false if the file is missing, in which case its folder is watched until it returns.
    @discardableResult private func watch() -> Bool {
        if observe(url.path, [.write, .extend, .delete, .rename], { [weak self] in
            guard let self, let source = self.source else { return }
            let replaced = !source.data.isDisjoint(with: [.delete, .rename])
            self.schedule { [weak self] in replaced ? self?.reopen() : self?.handler() }
            if replaced { source.cancel(); self.source = nil }
        }) { return true }

        let watching = observe(url.deletingLastPathComponent().path, [.write, .delete, .rename]) { [weak self] in
            self?.schedule { [weak self] in self?.reopen() }
        }
        // The folder is gone too, or the file came back before we were watching.
        if !watching { schedule(after: 5) { [weak self] in self?.reopen() } }
        else if access(url.path, R_OK) == 0 { schedule { [weak self] in self?.reopen() } }
        return false
    }

    private func observe(_ path: String, _ events: DispatchSource.FileSystemEvent, _ changed: @escaping () -> Void) -> Bool {
        source?.cancel()
        source = nil
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: .main)
        s.setEventHandler(handler: changed)
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
        return true
    }

    private func reopen() {
        if watch() { handler() }
    }

    /// Waits for a burst of writes to settle, but not for ever: a busy file still refreshes.
    private func schedule(after delay: TimeInterval = 0.03, _ work: @escaping () -> Void) {
        pending?.cancel()
        let now = DispatchTime.now(), since = waitingSince ?? now
        waitingSince = since
        let item = DispatchWorkItem { [weak self] in self?.waitingSince = nil; work() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: min(now + delay, since + max(delay, 0.25)), execute: item)
    }
}
