import Foundation
import os

/// The Claude app's own words for its menu commands in each language it speaks, read from its own files.
/// Asked only when the menu is not in English.
enum MenuWords {
    private static let kept = OSAllocatedUnfairLock<(stamp: Date?, words: [String: Set<String>])>(initialState: (nil, [:]))

    static func of(_ english: String, in app: URL?) -> Set<String> {
        guard let archive = app?.appendingPathComponent("Contents/Resources/app.asar") else { return [] }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: archive.path))?[.modificationDate] as? Date
        return kept.withLock { kept in
            // Read again after an update of the app, and when the last look caught it half written.
            if kept.words.isEmpty || kept.stamp != stamp { kept = (stamp, read(archive)) }
            return kept.words[english] ?? []
        }
    }

    /// The archive starts with a list of its files; each language is one of them: `{ "id": "words" }`.
    static func read(_ archive: URL, wanted: Set<String> = ClaudeMenu.words) -> [String: Set<String>] {
        guard let file = try? FileHandle(forReadingFrom: archive), let head = try? file.read(upToCount: 16), head.count == 16 else { return [:] }
        func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(head[head.startIndex + at + $1]) << (8 * $1) } }
        let (start, length) = (8 + number(4), number(12))
        guard length > 0, length < 50_000_000, let list = try? file.read(upToCount: length),
              let tree = (try? JSONSerialization.jsonObject(with: list)) as? [String: Any],
              let resources = files(of: tree)["resources"], let folder = files(of: resources)["i18n"] else { return [:] }
        func words(_ entry: [String: Any]) -> [String: String] {
            guard let size = entry["size"] as? Int, size < 20_000_000, let at = (entry["offset"] as? String).flatMap(UInt64.init),
                  (try? file.seek(toOffset: UInt64(start) + at)) != nil, let data = try? file.read(upToCount: size) else { return [:] }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
        }
        let languages = files(of: folder).filter { $0.key.hasSuffix(".json") }
        guard let english = languages["en-US.json"].map(words) else { return [:] }
        let ids = english.filter { wanted.contains($0.value) }
        var all: [String: Set<String>] = [:]
        for (name, entry) in languages where name != "en-US.json" {
            let theirs = words(entry)
            for (id, word) in ids { if let one = theirs[id], !one.isEmpty { all[word, default: []].insert(one) } }
        }
        return all
    }

    private static func files(of folder: [String: Any]) -> [String: [String: Any]] { folder["files"] as? [String: [String: Any]] ?? [:] }
}
