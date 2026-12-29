import Foundation

/// `plain` is the built-in base style. Other themes are CSS files: bundled ones, plus `~/.config/mdv/themes`, which wins on a name clash.
enum Themes {
    static let userDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/mdv/themes", isDirectory: true)
    private static let bundled = Bundle.main.resourceURL?.appendingPathComponent("themes", isDirectory: true)

    /// Falls back when the saved theme's file has gone.
    static var current: String {
        guard let name = UserDefaults.standard.string(forKey: "theme"), name == "plain" || url(name) != nil else { return "tide" }
        return name
    }

    static func names() -> [String] {
        let files = [bundled, userDirectory].compactMap { $0 }.flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }
        let names = Set(files.filter { $0.pathExtension == "css" }.map { $0.deletingPathExtension().lastPathComponent })
        return names.union(["plain"]).sorted()
    }

    static func url(_ name: String) -> URL? {
        guard !name.contains("/") else { return nil }
        return [userDirectory, bundled].compactMap { $0?.appendingPathComponent(name + ".css") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// `@import "other.css";` pulls in another theme by name, ahead of this one's own rules.
    static func css(_ name: String, importedBy parents: Set<String> = []) -> String {
        guard !parents.contains(name), let source = url(name).flatMap({ try? String(contentsOf: $0, encoding: .utf8) }) else { return "" }
        let imports = importRule.matches(in: source, range: NSRange(source.startIndex..., in: source))
            .compactMap { Range($0.range(at: 1), in: source).map { String(source[$0]) } }
        return (imports.map { css($0, importedBy: parents.union([name])) } + [source]).joined(separator: "\n")
    }
    private static let importRule = try! NSRegularExpression(pattern: #"^\s*@import\s+["']([^"'/]+)\.css["']\s*;"#, options: .anchorsMatchLines)
}
