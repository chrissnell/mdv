import AppKit

struct CSSParser {
    private let text: [Character]
    private var pos = 0
    private let dark: Bool

    init(_ source: String, dark: Bool) {
        // Swift folds CRLF into one Character; normalize so whitespace checks stay simple.
        var clean = ""
        var rest = source.replacingOccurrences(of: "\r\n", with: "\n")[...]
        while let open = rest.range(of: "/*") {
            clean += rest[..<open.lowerBound] + " "
            rest = rest.range(of: "*/", range: open.upperBound..<rest.endIndex).map { rest[$0.upperBound...] } ?? ""
        }
        text = Array(clean + rest)
        self.dark = dark
    }

    mutating func parse(_ emit: (String, [(String, String)]) -> Void) {
        while pos < text.count {
            let prelude = read(until: "{;}").trimmingCharacters(in: .whitespacesAndNewlines)
            guard pos < text.count else { return }
            let stop = text[pos]
            pos += 1
            guard stop == "{" else { continue }   // stray `}` (end of @media) or `@import …;`
            if prelude.hasPrefix("@") {
                if !mediaMatches(prelude) { skipBlock() }
            } else {
                emit(prelude, declarations())
            }
        }
    }

    private func mediaMatches(_ prelude: String) -> Bool {
        let p = prelude.lowercased().filter { !$0.isWhitespace }
        guard p.hasPrefix("@media") else { return false }
        if p.contains("prefers-color-scheme:dark") { return dark }
        if p.contains("prefers-color-scheme:light") { return !dark }
        return p == "@mediascreen" || p == "@mediaall"
    }

    private mutating func declarations() -> [(String, String)] {
        var result: [(String, String)] = []
        while pos < text.count {
            let decl = read(until: ";}")
            if let colon = decl.firstIndex(of: ":") {
                let key = decl[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = decl[decl.index(after: colon)...]
                    .replacingOccurrences(of: "!important", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty, !value.isEmpty { result.append((key, value)) }
            }
            guard pos < text.count else { break }
            let stop = text[pos]
            pos += 1
            if stop == "}" { break }
        }
        return result
    }

    private mutating func skipBlock() {
        var depth = 1
        while pos < text.count, depth > 0 {
            if text[pos] == "{" { depth += 1 } else if text[pos] == "}" { depth -= 1 }
            pos += 1
        }
    }

    private mutating func read(until stops: String) -> String {
        let start = pos
        while pos < text.count, !stops.contains(text[pos]) { pos += 1 }
        return String(text[start..<pos])
    }

    /// Splits on whitespace, keeping `rgb(1, 2, 3)` whole.
    static func words(_ value: String) -> [String] {
        var out: [String] = [], current = "", depth = 0
        for c in value {
            if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
            if c.isWhitespace && depth == 0 {
                if !current.isEmpty { out.append(current); current = "" }
            } else { current.append(c) }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

enum CSSColor {
    private static let named: [String: String] = [
        "black": "#000", "white": "#fff", "red": "#f00", "green": "#008000", "blue": "#00f",
        "yellow": "#ff0", "orange": "#ffa500", "purple": "#800080", "gray": "#808080", "grey": "#808080",
        "silver": "#c0c0c0", "pink": "#ffc0cb", "teal": "#008080", "navy": "#000080", "transparent": "#0000",
    ]

    static func parse(_ raw: String) -> NSColor? {
        let text = raw.lowercased()
        switch text {
        case "accentcolor": return .controlAccentColor
        case "canvas": return .textBackgroundColor
        case "canvastext": return .textColor
        default: break
        }
        if let hex = named[text] { return parse(hex) }
        if text.hasPrefix("#") { return hex(text.dropFirst()) }
        guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return nil }
        let parts = text[text.index(after: open)...].dropLast().split { " ,/".contains($0) }
        func value(_ i: Int, per: Double) -> Double? {
            guard i < parts.count else { return nil }
            if parts[i].hasSuffix("%") { return Double(parts[i].dropLast()).map { $0 / 100 } }
            return Double(parts[i].replacingOccurrences(of: "deg", with: "")).map { $0 / per }
        }
        let alpha = value(3, per: 1) ?? 1
        switch text[..<open] {
        case "rgb", "rgba":
            guard let r = value(0, per: 255), let g = value(1, per: 255), let b = value(2, per: 255) else { return nil }
            return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        case "hsl", "hsla":
            guard let h = value(0, per: 360), let s = value(1, per: 100), let l = value(2, per: 100) else { return nil }
            func channel(_ n: Double) -> Double {
                let k = (n + h * 12).truncatingRemainder(dividingBy: 12)
                return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1))
            }
            return NSColor(srgbRed: channel(0), green: channel(8), blue: channel(4), alpha: alpha)
        default: return nil
        }
    }

    private static func hex(_ digits: Substring) -> NSColor? {
        let full = digits.count <= 4 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
        guard full.count == 6 || full.count == 8, let n = UInt32(full, radix: 16) else { return nil }
        let v = full.count == 6 ? n << 8 | 0xff : n
        func c(_ shift: UInt32) -> CGFloat { CGFloat(v >> shift & 0xff) / 255 }
        return NSColor(srgbRed: c(24), green: c(16), blue: c(8), alpha: c(0))
    }
}
