// Hands files to mdv.app through LaunchServices and exits.
// Only Darwin and CoreFoundation are linked, to keep the command itself instant.
import CoreFoundation
import Darwin

let usage = """
usage: mdv [--theme NAME] FILE...
       command | mdv
       mdv --set-default

  -t, --theme NAME   switch theme (kept for next time)
      --set-default  open .md files with mdv by default
  -h, --help         show this help

Themes are CSS files in ~/.config/mdv/themes.

"""

func fail(_ message: String) -> Never {
    fputs("mdv: \(message)\n", stderr)
    exit(1)
}

func realPath(_ path: String) -> String? {
    guard let p = realpath(path, nil) else { return nil }
    defer { free(p) }
    return String(cString: p)
}

func run(_ arguments: [String]) -> Never {
    var argv = arguments.map { strdup($0) }
    argv.append(nil)
    execv(arguments[0], argv)
    fail("can't run \(arguments[0]): \(String(cString: strerror(errno)))")
}

// This binary lives at mdv.app/Contents/Resources/bin/mdv, usually reached via a symlink.
func contentsDirectory() -> String {
    var size: UInt32 = 0
    _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0, let path = realPath(String(cString: buffer)) else {
        fail("can't locate mdv.app")
    }
    let parts = path.split(separator: "/")
    guard parts.count > 3, parts.suffix(3).elementsEqual(["Resources", "bin", "mdv"]) else {
        fail("must run from inside mdv.app (try `make install`)")
    }
    return "/" + parts.dropLast(3).joined(separator: "/")
}

/// Copies piped input to a file the app can open. The app deletes it when its window closes.
func spool(_ input: Int32) -> String {
    var directory = Array(((getenv("TMPDIR").map { String(cString: $0) } ?? "/tmp") + "/mdv.XXXXXX").utf8CString)
    guard mkdtemp(&directory) != nil else { fail("can't create a temporary folder") }
    let path = String(cString: directory) + "/stdin.md"
    let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard fd >= 0 else { fail("can't write \(path)") }
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(input, &buffer, buffer.count)
        if n == 0 { break }
        if n < 0 {
            if errno == EINTR { continue }
            let reason = String(cString: strerror(errno))
            unlink(path)
            rmdir(&directory)
            fail("can't read input: \(reason)")
        }
        var offset = 0
        while offset < n {
            let written = buffer.withUnsafeBytes { write(fd, $0.baseAddress! + offset, n - offset) }
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { fail("can't write \(path)") }
            offset += written
        }
    }
    close(fd)
    return path
}

var files: [String] = []
var theme: String?
var arguments = CommandLine.arguments.dropFirst()
var optionsEnded = false

while let argument = arguments.popFirst() {
    if optionsEnded || argument == "-" || !argument.hasPrefix("-") { files.append(argument); continue }
    switch argument {
    case "--": optionsEnded = true
    case "-h", "--help": print(usage, terminator: ""); exit(0)
    case "-t", "--theme":
        guard let name = arguments.popFirst() else { fail("--theme needs a name") }
        theme = name
    case "--set-default": run([contentsDirectory() + "/MacOS/mdv-app", "--set-default"])
    default: fail("unknown option \(argument)\n\n\(usage)")
    }
}

let contents = contentsDirectory()

if let theme {
    let home = getenv("HOME").map { String(cString: $0) } ?? ""
    let candidates = ["\(home)/.config/mdv/themes", "\(contents)/Resources/themes"].map { "\($0)/\(theme).css" }
    guard theme == "plain" || candidates.contains(where: { access($0, R_OK) == 0 }) else { fail("no theme named \(theme)") }
    // `as CFString` would need Foundation.
    func cf(_ s: String) -> CFString { CFStringCreateWithCString(nil, s, CFStringBuiltInEncodings.UTF8.rawValue) }
    let domain = cf("dev.mdv.app")
    CFPreferencesSetAppValue(cf("theme"), cf(theme), domain)
    CFPreferencesAppSynchronize(domain)
}

if files.isEmpty && isatty(STDIN_FILENO) == 0 { files = ["-"] }
if files.isEmpty && theme != nil { exit(0) }
if files.isEmpty { fputs(usage, stderr); exit(2) }

let paths = files.map { file -> String in
    if file == "-" { return spool(STDIN_FILENO) }
    guard let path = realPath(file) else { fail("\(file): \(String(cString: strerror(errno)))") }
    var info = stat()
    guard stat(path, &info) == 0, info.st_mode & S_IFMT != S_IFDIR else { fail("\(file): is a directory") }
    guard access(path, R_OK) == 0 else { fail("\(file): permission denied") }
    // A pipe, such as `mdv <(command)`, exists only in this process.
    if info.st_mode & S_IFMT != S_IFREG {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { fail("\(file): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        return spool(fd)
    }
    return path
}

let bundle = contents.split(separator: "/").dropLast().joined(separator: "/")
run(["/usr/bin/open", "-a", "/" + bundle] + paths)
