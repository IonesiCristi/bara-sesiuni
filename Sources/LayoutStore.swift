import Foundation

/// The widths as the Claude app keeps them on this Mac: how the halves share the chat, and how wide the sidebar is.
/// They come late (up to a minute), so the bar follows the mouse first and this puts right whatever it missed.
struct Kept: Equatable {
    /// Empty when the halves are equal, nil when nothing is known.
    var weights: [Double]?
    var sidebar: Double?
    /// Counts up with everything the app's page writes: a higher one means that all earlier changes are in.
    var stamp: UInt64 = 0
}

/// Reads two values from the app's local storage (a LevelDB folder). It writes nothing, and looks at no other value.
actor LayoutStore {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/Local Storage/leveldb")
    private static let origin = Array("_https://claude.ai\u{0}".utf8)
    private static let halves = origin + [1] + Array("desktop-frame.paneStore.v1".utf8)
    private static let frame = origin + [1] + Array("dframe-store".utf8)

    /// What one file says: the newest of each value, with its number.
    struct Found { var stamp: UInt64 = 0; var halves: (at: UInt64, value: [UInt8]?)?; var frame: (at: UInt64, value: [UInt8]?)? }

    private let folder: URL
    /// A table never changes once it is written.
    private var tables: [String: Found] = [:]
    private var seen: [String: String] = [:]
    private var last: Kept?

    init(folder: URL = LayoutStore.folder) { self.folder = folder }

    /// Nil when nothing was written since the last look, or the files changed under the reader's eyes.
    func look() -> Kept? {
        let files = list()
        guard !files.isEmpty, files != seen else { return nil }
        var all = Found()
        for name in files.keys {
            let one: Found
            if let known = tables[name] { one = known } else {
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
                let isTable = name.hasSuffix(".ldb")
                guard let read = isTable ? try? LayoutStore.table([UInt8](data)) : LayoutStore.log([UInt8](data)) else { return nil }
                if isTable { tables[name] = read }
                one = read
            }
            all.stamp = max(all.stamp, one.stamp)
            if let new = one.halves, new.at >= all.halves?.at ?? 0 { all.halves = new }
            if let new = one.frame, new.at >= all.frame?.at ?? 0 { all.frame = new }
        }
        tables = tables.filter { files[$0.key] != nil }
        // The app tidies its files from time to time: what was read while it did may be half the story.
        guard Set(list().keys) == Set(files.keys), all.stamp >= last?.stamp ?? 0 else { return nil }
        seen = files
        var kept = Kept(stamp: all.stamp)
        if let state = LayoutStore.state(all.halves?.value) {
            kept.weights = ((state["colWeightsByMode"] as? [String: Any])?["code"] as? [NSNumber])?.map(\.doubleValue) ?? []
        }
        kept.sidebar = (LayoutStore.state(all.frame?.value)?["sidebarWidth"] as? NSNumber)?.doubleValue
        // Neither value is there: another version of the app, or another account's page. That says nothing.
        guard all.halves?.value != nil || all.frame?.value != nil else { return nil }
        last = kept
        return kept
    }

    private func list() -> [String: String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return Dictionary(files.filter { ["ldb", "log"].contains($0.pathExtension) }.map { file in
            var file = file
            file.removeAllCachedResourceValues()
            let facts = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return (file.lastPathComponent, "\(facts?.fileSize ?? 0) \(facts?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }, uniquingKeysWith: { $1 })
    }

    /// The store's own JSON; its first byte says how the letters are written.
    static func state(_ value: [UInt8]?) -> [String: Any]? {
        guard let value, let kind = value.first else { return nil }
        let text = kind == 1 ? String(bytes: value.dropFirst(), encoding: .isoLatin1) : String(bytes: value.dropFirst(), encoding: .utf16LittleEndian)
        return (text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any])?["state"] as? [String: Any]
    }

    // MARK: The files

    enum Broken: Error { case file }

    /// Walks through bytes and never past their end.
    struct Reader {
        let bytes: ArraySlice<UInt8>
        var at: Int
        init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes; at = bytes.startIndex }
        var isAtEnd: Bool { at >= bytes.endIndex }
        mutating func byte() throws -> UInt8 { guard at < bytes.endIndex else { throw Broken.file }; defer { at += 1 }; return bytes[at] }
        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= bytes.endIndex - at else { throw Broken.file }
            defer { at += count }
            return bytes[at..<at + count]
        }
        mutating func number(_ size: Int) throws -> UInt64 { try take(size).reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        mutating func count() throws -> Int {
            var (value, shift) = (UInt64(0), UInt64(0))
            while true {
                let one = try byte()
                guard shift < 63 else { throw Broken.file }
                value |= UInt64(one & 127) << shift
                if one < 128 { guard value < 1 << 40 else { throw Broken.file }; return Int(value) }
                shift += 7
            }
        }
    }

    private static func note(_ key: ArraySlice<UInt8>, _ at: UInt64, _ value: ArraySlice<UInt8>?, in found: inout Found) {
        guard key.starts(with: origin) else { return }
        found.stamp = max(found.stamp, at)
        if key.elementsEqual(halves) { if at >= found.halves?.at ?? 0 { found.halves = (at, value.map(Array.init)) } }
        else if key.elementsEqual(frame), at >= found.frame?.at ?? 0 { found.frame = (at, value.map(Array.init)) }
    }

    static func table(_ file: [UInt8]) throws -> Found {
        guard file.count > 48 else { throw Broken.file }
        func block(_ at: Int, _ size: Int) throws -> [UInt8] {
            guard at >= 0, size >= 0, at < file.count, size < file.count - at else { throw Broken.file }
            let raw = file[at..<at + size]
            switch file[at + size] { case 0: return Array(raw); case 1: return try unpacked(raw); default: throw Broken.file }
        }
        var foot = Reader(file[(file.count - 48)...]), found = Found()
        _ = try foot.count(); _ = try foot.count()
        try entries(block(foot.count(), foot.count())) { _, place in
            var place = Reader(place)
            try entries(block(place.count(), place.count())) { key, value in
                guard key.count >= 8 else { throw Broken.file }
                var tail = Reader(key.suffix(8))
                let mark = try tail.number(8)
                note(key.dropLast(8), mark >> 8, mark & 255 == 1 ? value : nil, in: &found)
            }
        }
        return found
    }

    private static func entries(_ block: [UInt8], _ each: (ArraySlice<UInt8>, ArraySlice<UInt8>) throws -> Void) throws {
        guard block.count >= 4 else { throw Broken.file }
        var tail = Reader(block.suffix(4))
        let marks = Int(try tail.number(4)), end = block.count - 4 - 4 * marks
        guard end >= 0 else { throw Broken.file }
        var reader = Reader(block[..<end]), key: [UInt8] = []
        while !reader.isAtEnd {
            let (same, more, size) = (try reader.count(), try reader.count(), try reader.count())
            guard same <= key.count else { throw Broken.file }
            key.removeLast(key.count - same)
            key += try reader.take(more)
            try each(key[...], reader.take(size))
        }
    }

    /// Snappy, the way the tables are packed.
    static func unpacked(_ raw: ArraySlice<UInt8>) throws -> [UInt8] {
        var reader = Reader(raw)
        let size = try reader.count()
        guard size < 64_000_000 else { throw Broken.file }
        var out: [UInt8] = []
        out.reserveCapacity(size)
        while !reader.isAtEnd {
            let tag = Int(try reader.byte())
            if tag & 3 == 0 {
                var count = tag >> 2
                if count >= 60 { count = Int(try reader.number(count - 59)) }
                out += try reader.take(count + 1)
                continue
            }
            let count, back: Int
            switch tag & 3 {
            case 1: count = ((tag >> 2) & 7) + 4; back = ((tag >> 5) << 8) | Int(try reader.byte())
            case 2: count = (tag >> 2) + 1; back = Int(try reader.number(2))
            default: count = (tag >> 2) + 1; back = Int(try reader.number(4))
            }
            guard back > 0, back <= out.count, out.count + count <= size else { throw Broken.file }
            for _ in 0..<count { out.append(out[out.count - back]) }
        }
        guard out.count == size else { throw Broken.file }
        return out
    }

    /// What was written last. The app may be in the middle of a line: that one waits for the next look.
    static func log(_ file: [UInt8]) -> Found {
        var found = Found(), reader = Reader(file[...]), whole: [UInt8] = []
        let page = 32_768
        while file.count - reader.at >= 7 {
            if page - reader.at % page < 7 { reader.at += page - reader.at % page; continue }
            guard (try? reader.take(4)) != nil, let size = try? reader.number(2), let kind = try? reader.byte(), kind > 0, kind < 5,
                  let part = try? reader.take(Int(size)) else { break }
            if kind < 3 { whole = [] }
            whole += part
            if kind == 1 || kind == 4 { try? batch(whole, in: &found) }
        }
        return found
    }

    private static func batch(_ bytes: [UInt8], in found: inout Found) throws {
        var reader = Reader(bytes[...])
        let first = try reader.number(8), many = try reader.number(4)
        for i in 0..<many {
            let isValue = try reader.byte() == 1
            let key = try reader.take(reader.count())
            note(key, first &+ i, isValue ? try reader.take(reader.count()) : nil, in: &found)
        }
    }
}
