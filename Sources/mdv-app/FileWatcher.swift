import Foundation

/// Calls back when a file's contents change, surviving editors that save by replacing it.
final class FileWatcher {
    private let url: URL
    private let handler: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(_ url: URL, handler: @escaping () -> Void) {
        self.url = url
        self.handler = handler
        watch()
    }

    deinit { source?.cancel(); pending?.cancel() }

    private func watch() {
        source?.cancel()
        source = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return schedule(after: 0.5) { [weak self] in self?.reopen() } }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        s.setEventHandler { [weak self] in
            guard let self, let s = self.source else { return }
            let replaced = !s.data.isDisjoint(with: [.delete, .rename])
            self.schedule(after: 0.03) { [weak self] in replaced ? self?.reopen() : self?.handler() }
            if replaced { s.cancel(); self.source = nil }
        }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
    }

    private func reopen() {
        watch()
        if source != nil { handler() }
    }

    private func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) {
        pending?.cancel()
        let item = DispatchWorkItem(block: work)
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
