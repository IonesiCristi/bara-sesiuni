import Foundation

/// The kinds of words an editor gives colours to.
enum Ink: UInt8 { case keyword, string, number, comment, type, key, tag, heading, strong, link }

struct Stroke: Equatable { var at: Int; var end: Int; var ink: Ink }

/// Finds what to colour in a text. It reads letter by letter, once: a million letters take a few milliseconds.
enum Paint {
    /// Longer texts stay plain.
    static let most = 3_000_000

    private struct Grammar {
        var line: [[UInt16]] = []
        var blocks: [(open: [UInt16], close: [UInt16])] = []
        var quotes: Set<UInt16> = []
        /// Quotes that may hold many lines.
        var long: [[UInt16]] = []
        var words: Set<String> = []
        var isCaseless = false
        /// A word before «:» is a name: JSON, YAML, CSS.
        var hasKeys = false
        var hasTypes = false
    }

    private static func units(_ text: String) -> [UInt16] { Array(text.utf16) }
    private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    private static let script = words("abstract any as async await break case catch class const continue debugger default delete do else enum export extends false finally for from function get if implements import in infer instanceof interface keyof let namespace new null number of private protected public readonly return satisfies set static string super switch this throw true try type typeof undefined var void while yield boolean")
    private static let grammars: [String: Grammar] = {
        let slashes = [units("//")], stars = [(units("/*"), units("*/"))], both: Set<UInt16> = [34, 39], ticks = [units("`")]
        var all: [String: Grammar] = [:]
        func add(_ kinds: String, _ one: Grammar) { for kind in kinds.split(separator: " ") { all[String(kind)] = one } }
        add("js mjs cjs jsx ts tsx mts cts vue svelte astro", Grammar(line: slashes, blocks: stars, quotes: both, long: ticks, words: script, hasTypes: true))
        add("json jsonl json5 jsonc webmanifest", Grammar(line: slashes, blocks: stars, quotes: [34], words: words("true false null"), hasKeys: true))
        add("css scss sass less", Grammar(line: [], blocks: stars, quotes: both, words: words("important inherit initial unset none auto"), hasKeys: true))
        add("py", Grammar(line: [units("#")], quotes: both, long: [units("\"\"\""), units("'''")], words: words("and as assert async await break class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield case"), hasTypes: true))
        add("swift", Grammar(line: slashes, blocks: stars, quotes: [34], long: [units("\"\"\"")], words: words("actor as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func get guard if import in indirect init inout internal is lazy let mutating nil nonisolated open override private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while"), hasTypes: true))
        add("go rs java kt c h cpp hpp cs m mm dart php", Grammar(line: slashes, blocks: stars, quotes: both, long: ticks, words: words("abstract auto bool break case catch chan char class const continue crate default defer delete do double dyn echo else enum extends extern false final finally float fn for foreach fun func function go goto if impl implements import in int interface internal let long loop map match mod mut namespace new nil null nullptr object override package private protected pub public range ref return select self short signed sizeof static string struct super switch template this throw throws trait true try type typedef union unsafe unsigned use using val var virtual void volatile when where while"), hasTypes: true))
        add("sh zsh bash command fish rb env ini conf cfg toml gitignore dockerfile r", Grammar(line: [units("#")], quotes: both, words: words("begin case class def do done elif else elsif end esac exit export false fi for function if in local module nil require return self set source then true unless until while yield echo cd")))
        add("yml yaml", Grammar(line: [units("#")], quotes: both, words: words("true false null yes no on off"), hasKeys: true))
        add("sql", Grammar(line: [units("--")], blocks: stars, quotes: both, words: words("add all alter and as asc begin between by cascade case check column commit constraint create cross default delete desc distinct drop else end exists false foreign from full function grant group having if in index inner insert into is join key language left like limit not null offset on or order outer policy primary references returns right rollback row select set table then to trigger true union unique update using values view when where with"), isCaseless: true))
        add("lua", Grammar(line: [units("--")], quotes: both, words: words("and break do else elseif end false for function goto if in local nil not or repeat return then true until while")))
        return all
    }()

    static func strokes(_ text: [UInt16], kind: String) -> [Stroke] {
        guard text.count <= most else { return [] }
        switch kind {
        case "md", "markdown", "mdx": return markdown(text)
        case "html", "htm", "xml", "svg", "plist": return tags(text)
        default: return grammars[kind].map { code(text, $0) } ?? []
        }
    }

    private static func isWord(_ c: UInt16) -> Bool { c >= 97 && c <= 122 || c >= 65 && c <= 90 || c >= 48 && c <= 57 || c == 95 || c == 36 || c > 127 }
    private static func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
    private static func starts(_ text: [UInt16], _ at: Int, _ what: [UInt16]) -> Bool {
        guard at + what.count <= text.count else { return false }
        for i in what.indices where text[at + i] != what[i] { return false }
        return true
    }
    /// Where `what` ends after `at`, or the end of the text.
    private static func past(_ text: [UInt16], _ at: Int, _ what: [UInt16], escapes: Bool = false) -> Int {
        var i = at
        while i < text.count {
            if escapes, text[i] == 92 { i += 2; continue }
            if starts(text, i, what) { return i + what.count }
            i += 1
        }
        return text.count
    }
    private static func lineEnd(_ text: [UInt16], _ at: Int) -> Int {
        var i = at
        while i < text.count, text[i] != 10 { i += 1 }
        return i
    }

    private static func code(_ text: [UInt16], _ g: Grammar) -> [Stroke] {
        var out: [Stroke] = [], i = 0
        let isHash = g.line.contains([35])
        outer: while i < text.count {
            let c = text[i]
            if c == 32 || c == 10 || c == 9 { i += 1; continue }
            // «#» begins a comment only at the start of a word: not in $# or a colour.
            for one in g.line where starts(text, i, one) && (!isHash || i == 0 || text[i - 1] == 32 || text[i - 1] == 9 || text[i - 1] == 10) {
                let end = lineEnd(text, i)
                out.append(Stroke(at: i, end: end, ink: .comment)); i = end
                continue outer
            }
            for one in g.blocks where starts(text, i, one.open) {
                let end = past(text, i + one.open.count, one.close)
                out.append(Stroke(at: i, end: end, ink: .comment)); i = end
                continue outer
            }
            for one in g.long where starts(text, i, one) {
                let end = past(text, i + one.count, one, escapes: true)
                out.append(Stroke(at: i, end: min(end, text.count), ink: .string)); i = end
                continue outer
            }
            if g.quotes.contains(c) {
                var end = i + 1
                while end < text.count, text[end] != c, text[end] != 10 { end += text[end] == 92 ? 2 : 1 }
                end = min(text.count, end < text.count && text[end] == c ? end + 1 : end)
                out.append(Stroke(at: i, end: end, ink: g.hasKeys && isKey(text, end) ? .key : .string)); i = end
                continue
            }
            if isDigit(c) {
                var end = i + 1
                while end < text.count, isWord(text[end]) || text[end] == 46 { end += 1 }
                out.append(Stroke(at: i, end: end, ink: .number)); i = end
                continue
            }
            if isWord(c) {
                var end = i + 1
                while end < text.count, isWord(text[end]) || g.hasKeys && text[end] == 45 { end += 1 }
                if end - i <= 16, case let word = String(decoding: text[i..<end], as: UTF16.self), g.words.contains(g.isCaseless ? word.lowercased() : word) {
                    out.append(Stroke(at: i, end: end, ink: .keyword))
                } else if g.hasKeys, isKey(text, end) {
                    out.append(Stroke(at: i, end: end, ink: .key))
                } else if g.hasTypes, c >= 65, c <= 90 {
                    out.append(Stroke(at: i, end: end, ink: .type))
                }
                i = end
                continue
            }
            i += 1
        }
        return out
    }

    /// Whether «:» comes next.
    private static func isKey(_ text: [UInt16], _ at: Int) -> Bool {
        var i = at
        while i < text.count, text[i] == 32 { i += 1 }
        return i < text.count && text[i] == 58
    }

    private static func tags(_ text: [UInt16]) -> [Stroke] {
        var out: [Stroke] = [], i = 0
        while i < text.count {
            guard text[i] == 60 else { i += 1; continue }
            if starts(text, i, units("<!--")) {
                let end = past(text, i + 4, units("-->"))
                out.append(Stroke(at: i, end: end, ink: .comment)); i = end
                continue
            }
            var at = i + 1
            if at < text.count, text[at] == 47 || text[at] == 33 || text[at] == 63 { at += 1 }
            guard at < text.count, isWord(text[at]) else { i += 1; continue }
            var end = at
            while end < text.count, isWord(text[end]) || text[end] == 45 || text[end] == 58 { end += 1 }
            out.append(Stroke(at: i, end: end, ink: .tag))
            i = end
            while i < text.count, text[i] != 62 {
                if text[i] == 34 || text[i] == 39 {
                    let close = past(text, i + 1, [text[i]])
                    out.append(Stroke(at: i, end: close, ink: .string)); i = close
                } else if isWord(text[i]) {
                    var stop = i
                    while stop < text.count, isWord(text[stop]) || text[stop] == 45 || text[stop] == 58 { stop += 1 }
                    out.append(Stroke(at: i, end: stop, ink: .key)); i = stop
                } else { i += 1 }
            }
            if i < text.count { out.append(Stroke(at: i, end: i + 1, ink: .tag)); i += 1 }
        }
        return out
    }

    private static func markdown(_ text: [UInt16]) -> [Stroke] {
        var out: [Stroke] = [], i = 0, isCode = false
        while i < text.count {
            let end = lineEnd(text, i)
            var at = i
            while at < end, text[at] == 32 || text[at] == 9 { at += 1 }
            if starts(text, at, [96, 96, 96]) || starts(text, at, [126, 126, 126]) {
                isCode.toggle()
                out.append(Stroke(at: i, end: end, ink: .string))
            } else if isCode {
                if end > i { out.append(Stroke(at: i, end: end, ink: .string)) }
            } else if at < end, text[at] == 35, let gap = text[at..<end].firstIndex(where: { $0 != 35 }), text[gap] == 32 {
                out.append(Stroke(at: i, end: end, ink: .heading))
            } else {
                if at < end, text[at] == 62 { out.append(Stroke(at: at, end: at + 1, ink: .comment)); at += 1 }
                if at + 1 < end, text[at] == 45 || text[at] == 42 || text[at] == 43, text[at + 1] == 32 { out.append(Stroke(at: at, end: at + 1, ink: .keyword)); at += 1 }
                // The next «]» and «)», looked for once, and not again from each «[».
                var square = -1, round = -1
                while at < end {
                    if text[at] == 91 {
                        if square < at { square = text[at..<end].firstIndex(of: 93) ?? end }
                        if square + 1 < end, text[square + 1] == 40, round < square { round = text[square..<end].firstIndex(of: 41) ?? end }
                    }
                    if text[at] == 96, let close = text[(at + 1)..<end].firstIndex(of: 96) {
                        out.append(Stroke(at: at, end: close + 1, ink: .string)); at = close + 1
                    } else if starts(text, at, [42, 42]), at + 2 < end, let close = (at + 2..<max(at + 2, end - 1)).first(where: { text[$0] == 42 && text[$0 + 1] == 42 }) {
                        out.append(Stroke(at: at, end: close + 2, ink: .strong)); at = close + 2
                    } else if text[at] == 91, square + 1 < end, text[square + 1] == 40, round < end {
                        out.append(Stroke(at: at, end: square + 1, ink: .string))
                        out.append(Stroke(at: square + 1, end: round + 1, ink: .link)); at = round + 1
                    } else { at += 1 }
                }
            }
            i = end + 1
        }
        return out
    }
}
