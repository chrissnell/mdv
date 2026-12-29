import AppKit

enum Timing {
    /// Milliseconds since the kernel started this process.
    static func report(_ label: String) {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_starttime
        var now = timeval()
        gettimeofday(&now, nil)
        let ms = Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
        fputs(String(format: "%@: %.0f ms\n", label, ms), stderr)
    }
}

if CommandLine.arguments.contains("--set-default") {
    DefaultHandler.register { error in
        if let error { fputs("mdv: couldn't become the default viewer: \(error.localizedDescription)\n", stderr) }
        exit(error == nil ? 0 : 1)
    }
    dispatchMain()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
