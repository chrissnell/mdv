import Foundation

/// A single-pass lexer: good enough to colour a code block, cheap enough to never notice.
enum Highlighter {
    struct Language {
        var line: [String] = []
        var block: (String, String)?
        var quotes = "\"'"
        var tripleQuotes = false
        var keywords: Set<String> = []
        var keys = false               // `name:` / `"name":` / `name =` are properties
        var foldCase = false
        var types = true               // Capitalised words are type names
    }

    typealias Token = (range: NSRange, cls: String)

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    private static let cFamily = "if else for while do switch case default break continue return struct enum const static void true false null sizeof typedef union extern goto volatile inline int char long short unsigned signed float double bool auto register include define ifdef ifndef endif pragma"
    private static let js = "if else for while do switch case default break continue return const let var function class extends new this super import export from as async await yield try catch finally throw typeof instanceof in of delete void null undefined true false static get set interface type enum implements private public protected readonly namespace declare abstract keyof never any string number boolean unknown"

    private static let languages: [String: Language] = {
        func c(_ kw: String, quotes: String = "\"'") -> Language {
            Language(line: ["//"], block: ("/*", "*/"), quotes: quotes, keywords: words(kw))
        }
        func hash(_ kw: String, triple: Bool = false, keys: Bool = false) -> Language {
            Language(line: ["#"], tripleQuotes: triple, keywords: words(kw), keys: keys)
        }
        var swift = c("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func guard if import in indirect init inout internal is isolated lazy let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias unowned var weak where while", quotes: "\"")
        swift.tripleQuotes = true
        var sql = Language(line: ["--"], block: ("/*", "*/"), keywords: words("select from where and or not insert into values update set delete create table index view drop alter add column primary key foreign references join left right inner outer full on group by order having limit offset as distinct union all null is in like between exists case when then else end default unique constraint begin commit rollback with returning integer text varchar boolean timestamp true false"))
        sql.foldCase = true
        var css = c("important media import supports keyframes", quotes: "\"'")
        css.line = []; css.keys = true
        var shell = hash("if then else elif fi for while until do done case esac function in return exit export local readonly set unset source alias echo cd sudo")
        shell.types = false
        let table: [(String, Language)] = [
            ("swift", swift),
            ("go golang", c("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var nil true false iota string int int64 int32 uint uint64 byte rune error bool float64 any make new append len cap", quotes: "\"'`")),
            ("rust rs", c("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while", quotes: "\"")),
            ("js javascript jsx ts typescript tsx mjs", c(js, quotes: "\"'`")),
            ("c h cpp c++ cc hpp objc objective-c m", c(cFamily + " class public private protected virtual override template typename namespace using new delete this nullptr constexpr noexcept operator friend try catch throw explicit self nil YES NO")),
            ("java kotlin kt cs csharp scala dart php", c(cFamily + " class interface public private protected new this super import package extends implements throws throw try catch finally final abstract instanceof boolean byte null fun val var when object data override using namespace string async await is in function echo")),
            ("python py", hash("and as assert async await break class continue def del elif else except finally for from global if import in is lambda None nonlocal not or pass raise return True False try while with yield self match case", triple: true)),
            ("ruby rb", hash("alias and begin break case class def do else elsif end ensure false for if in module next nil not or redo require rescue retry return self super then true undef unless until when while yield attr_accessor attr_reader")),
            ("sh bash zsh shell console fish", shell),
            ("dockerfile docker make makefile", hash("FROM RUN CMD COPY ADD ENV ARG WORKDIR EXPOSE ENTRYPOINT USER VOLUME LABEL HEALTHCHECK AS ifeq ifneq ifdef else endif include define endef export")),
            ("yaml yml toml ini conf hcl tf terraform", hash("true false null yes no on off", keys: true)),
            ("json jsonc json5", Language(line: ["//"], block: ("/*", "*/"), keywords: words("true false null"), keys: true)),
            ("css scss less", css),
            ("sql postgres postgresql mysql sqlite", sql),
            ("lua", Language(line: ["--"], keywords: words("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"))),
            ("html xml svg plist vue", Language(block: ("<!--", "-->"))),
        ]
        var map: [String: Language] = [:]
        for (names, lang) in table { for n in names.split(separator: " ") { map[String(n)] = lang } }
        return map
    }()

    static func tokens(_ code: String, language name: String) -> [Token] {
        let name = name.lowercased()
        let s = Array(code.utf16)
        if name == "diff" || name == "patch" { return diff(s) }
        guard let lang = languages[name] else { return [] }
        let markup = ["html", "xml", "svg", "plist", "vue"].contains(name)

        var out: [Token] = []
        let n = s.count
        let quotes = Set(lang.quotes.utf16)
        let line = lang.line.map { Array($0.utf16) }
        let block = lang.block.map { (Array($0.0.utf16), Array($0.1.utf16)) }
        let nl: UInt16 = 10, backslash: UInt16 = 92, hash: UInt16 = 35, space: UInt16 = 32
        let lt: UInt16 = 60, gt: UInt16 = 62, colon: UInt16 = 58, equals: UInt16 = 61, slash: UInt16 = 47

        func at(_ i: Int, _ p: [UInt16]) -> Bool {
            guard i + p.count <= n else { return false }
            for k in 0..<p.count where s[i + k] != p[k] { return false }
            return true
        }
        func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
        func isIdent(_ c: UInt16) -> Bool {
            isDigit(c) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c > 127
        }
        func add(_ a: Int, _ b: Int, _ cls: String) { out.append((NSRange(location: a, length: b - a), cls)) }
        /// Whether a `:` or `=` follows, making the preceding token a property name.
        func isKey(_ end: Int) -> Bool {
            var j = end
            while j < n, s[j] == space { j += 1 }
            return j < n && (s[j] == colon || s[j] == equals)
        }

        var i = 0
        var inTag = false
        while i < n {
            let c = s[i]
            if let (open, close) = block, at(i, open) {
                var j = i + open.count
                while j < n, !at(j, close) { j += 1 }
                j = min(n, j + close.count)
                add(i, j, "comment"); i = j; continue
            }
            // `#` only opens a comment at a word boundary, so `$#` and `a#b` survive.
            if line.contains(where: { at(i, $0) }), c != hash || i == 0 || s[i - 1] == space || s[i - 1] == nl || s[i - 1] == 9 {
                var j = i
                while j < n, s[j] != nl { j += 1 }
                add(i, j, "comment"); i = j; continue
            }
            if markup {
                if c == lt {
                    var j = i + 1
                    while j < n, s[j] == slash || isIdent(s[j]) || s[j] == 45 || s[j] == colon { j += 1 }
                    if j > i + 1 { add(i, j, "keyword"); inTag = true }
                    i = max(j, i + 1); continue
                }
                if c == gt { if inTag { add(i, i + 1, "keyword") }; inTag = false; i += 1; continue }
                if !inTag { i += 1; continue }
            }
            if quotes.contains(c) {
                let triple = lang.tripleQuotes && at(i, [c, c, c])
                var j = i + (triple ? 3 : 1)
                while j < n {
                    if s[j] == backslash { j += 2; continue }
                    if triple ? at(j, [c, c, c]) : s[j] == c { j += triple ? 3 : 1; break }
                    if !triple, s[j] == nl, c != 96 { break }
                    j += 1
                }
                j = min(j, n)
                add(i, j, lang.keys && isKey(j) ? "property" : "string"); i = j; continue
            }
            if isIdent(c) {
                var j = i
                while j < n, isIdent(s[j]) || (lang.keys && s[j] == 45) || (isDigit(c) && s[j] == 46) { j += 1 }
                if isDigit(c) { add(i, j, "number") }
                else {
                    let word = String(decoding: s[i..<j], as: UTF16.self)
                    if (lang.keys || markup), isKey(j) { add(i, j, "property") }
                    else if lang.keywords.contains(lang.foldCase ? word.lowercased() : word) { add(i, j, "keyword") }
                    else if j < n, s[j] == 40 { add(i, j, "function") }
                    else if c >= 65 && c <= 90 && !lang.keys && lang.types { add(i, j, "type") }
                }
                i = j; continue
            }
            i += 1
        }
        return out
    }

    private static func diff(_ s: [UInt16]) -> [Token] {
        var out: [Token] = [], start = 0
        while start < s.count {
            var end = start
            while end < s.count, s[end] != 10 { end += 1 }
            let cls: String? = start == end ? nil : [43: "inserted", 45: "deleted", 64: "keyword"][s[start]]
            if let cls { out.append((NSRange(location: start, length: end - start), cls)) }
            start = end + 1
        }
        return out
    }
}
