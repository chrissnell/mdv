// Draws one Mermaid diagram: source on stdin, theme variables as JSON in the first argument, PNG on stdout.
// Diagrams come from documents that may be hostile, so this runs apart from the app, with no network,
// no writable files, no access to the reader's documents, and little time or memory.
import Foundation
import Mermaid

private let maxMemory = 600 << 20
private let maxPixels = 16_000_000

/// Reading fonts and asking the font server about them is all that drawing needs.
private let profile = """
(version 1)
(deny default)
(allow file-read-metadata)
(allow file-read* (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share") (subpath "/Library/Fonts")
    (regex #"^/Users/[^/]+/Library/Fonts/") (literal "/dev/urandom"))
(allow mach-lookup (global-name "com.apple.fonts") (global-name "com.apple.FontObjectsServer"))
(allow sysctl-read)
"""

// Exported by libSystem. The header marks it deprecated, though browsers still sandbox their helpers with it.
@_silgen_name("sandbox_init")
private func sandboxInit(_ profile: UnsafePointer<CChar>, _ flags: UInt64, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

private func fail(_ message: String) -> Never {
    fputs("mdv-mermaid: \(message)\n", stderr)
    exit(1)
}

var sandboxError: UnsafeMutablePointer<CChar>?
guard sandboxInit(profile, 0, &sandboxError) == 0 else { fail("no sandbox: \(sandboxError.map { String(cString: $0) } ?? "")") }

var cpu = rlimit(rlim_cur: 3, rlim_max: 3)
setrlimit(RLIMIT_CPU, &cpu)

// macOS doesn't enforce RLIMIT_AS, so watch the footprint instead.
Thread.detachNewThread {
    while true {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0) }
        }
        if result != 0 || info.ri_phys_footprint > UInt64(maxMemory) { _exit(1) }
        usleep(10_000)
    }
}

guard CommandLine.arguments.count == 2,
      let variables = try? JSONDecoder().decode([String: String].self, from: Data(CommandLine.arguments[1].utf8)) else {
    fail("usage: mdv-mermaid <theme variables> < source > png")
}
do {
    let source = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    let scene = try Mermaid.render(source, options: RenderOptions(theme: Theme(.base, variables: variables), background: .transparent))
    guard let png = scene.pngData(scale: 2, maxPixels: maxPixels) else { fail("nothing to draw") }
    try FileHandle.standardOutput.write(contentsOf: png)
} catch {
    fail("\(error)")
}
