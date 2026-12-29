import Foundation

/// A text as it stands on the disk: its letters, and how they are written, so that a save changes nothing else.
struct TextFile: Equatable {
    var text: String
    var encoding = String.Encoding.utf8
    var hasMark = false
    var isWindows = false

    /// Nil when it is no text.
    init?(_ data: Data) {
        let head = data.prefix(3)
        if head.starts(with: [0xEF, 0xBB, 0xBF]) {
            guard let found = String(data: data.dropFirst(3), encoding: .utf8) else { return nil }
            (text, hasMark) = (found, true)
        } else if head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) {
            let kind: String.Encoding = head.first == 0xFF ? .utf16LittleEndian : .utf16BigEndian
            guard let found = String(data: data.dropFirst(2), encoding: kind) else { return nil }
            (text, encoding, hasMark) = (found, kind, true)
        } else {
            guard !data.prefix(8192).contains(0) else { return nil }
            if let found = String(data: data, encoding: .utf8) { text = found } else {
                // UTF-8 with a broken letter somewhere is no old writing: read as one, every «ă» in it would be spoiled at the next save.
                let odd = String(decoding: data, as: UTF8.self).unicodeScalars.filter { $0.value > 127 }
                guard odd.count <= 2 * odd.filter({ $0 == "\u{FFFD}" }).count else { return nil }
                // Old Romanian texts. What has many control letters is no text at all.
                guard data.prefix(8192).filter({ $0 < 9 || $0 > 13 && $0 < 32 }).count * 50 < min(8192, data.count) + 50,
                      let found = String(data: data, encoding: .windowsCP1250) ?? String(data: data, encoding: .isoLatin1) else { return nil }
                (text, encoding) = (found, .windowsCP1250)
                if text.data(using: encoding) != data { encoding = .isoLatin1; text = String(data: data, encoding: .isoLatin1) ?? found }
            }
        }
        // As editors do: one kind of line end inside, the file's own kind on the disk.
        if text.utf8.contains(13) {
            let pairs = text.utf8.reduce(into: (last: UInt8(0), pairs: 0, lines: 0)) { sum, one in
                if one == 10 { sum.lines += 1; if sum.last == 13 { sum.pairs += 1 } }
                sum.last = one
            }
            isWindows = pairs.pairs * 2 > pairs.lines
            text = text.replacingOccurrences(of: "\r\n", with: "\n")
        }
    }

    /// Whether its own writing knows every letter.
    var fits: Bool { text.data(using: encoding) != nil }

    var data: Data {
        let whole = isWindows ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
        let mark: [UInt8] = !hasMark ? [] : encoding == .utf8 ? [0xEF, 0xBB, 0xBF] : encoding == .utf16LittleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF]
        // A letter the old writing does not know: then the whole file becomes UTF-8.
        return Data(mark) + (whole.data(using: encoding) ?? Data(whole.utf8))
    }

    /// Puts it in the place of the file. The new one is whole before the old one goes, and keeps its rights and its marks.
    func write(to path: String) throws {
        let home = URL(fileURLWithPath: path).resolvingSymlinksInPath(), files = FileManager.default
        guard files.fileExists(atPath: home.path) else {
            try files.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
            return try data.write(to: home, options: .atomic)
        }
        guard files.isWritableFile(atPath: home.path) else { throw CocoaError(.fileWriteNoPermission) }
        let box = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true)
        defer { try? files.removeItem(at: box) }
        let new = box.appendingPathComponent(home.lastPathComponent)
        try data.write(to: new)
        _ = try files.replaceItemAt(home, withItemAt: new)
    }
}

/// Tells one state of a file from another.
struct DiskStamp: Codable, Equatable {
    var time: Double, size: Int64, node: UInt64

    init?(_ path: String) {
        var facts = stat()
        guard stat(path, &facts) == 0 else { return nil }
        time = Double(facts.st_mtimespec.tv_sec) + Double(facts.st_mtimespec.tv_nsec) / 1e9
        (size, node) = (facts.st_size, facts.st_ino)
    }
}

/// Texts that were changed and not saved: they outlive the bar.
struct Unsaved: Codable {
    var path: String, text: String, stamp: DiskStamp?
    /// What the file said when the change began.
    var base: String?

    nonisolated(unsafe) static var folder = HelperLine.folder.appendingPathComponent("unsaved")

    private static func place(_ path: String) -> URL {
        // The name says nothing of the file; letters only.
        let sum = path.utf8.reduce(into: (UInt64(14_695_981_039_346_656_037), UInt64(5381))) { $0.0 = ($0.0 ^ UInt64($1)) &* 1_099_511_628_211; $0.1 = $0.1 &* 33 &+ UInt64($1) }
        return folder.appendingPathComponent(String(sum.0, radix: 36) + String(sum.1, radix: 36) + ".json")
    }

    func keep() {
        try? FileManager.default.createDirectory(at: Unsaved.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let home = Unsaved.place(path)
        // For this person's eyes only: it may be a file with keys.
        if (try? JSONEncoder().encode(self).write(to: home, options: .atomic)) != nil { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.path) }
    }

    static func of(_ path: String) -> Unsaved? {
        guard let data = try? Data(contentsOf: place(path)), let one = try? JSONDecoder().decode(Unsaved.self, from: data), one.path == path else { return nil }
        return one
    }

    static func drop(_ path: String) { try? FileManager.default.removeItem(at: place(path)) }
}
