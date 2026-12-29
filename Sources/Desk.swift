import Foundation

/// An open file stands among the sessions as a tab; its id is its path.
enum FileID {
    static let prefix = "file:"
    static func of(_ path: String) -> String { prefix + path }
    static func path(_ id: String) -> String? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }
    static func isFile(_ id: String) -> Bool { id.hasPrefix(prefix) }
}

/// The open files of each half. The Claude app knows nothing of them: a file lies over its half, and the session waits below.
struct Desk: Codable, Equatable {
    struct Slot: Codable, Equatable {
        /// Every tab above the half: sessions as they stood last, with the files between them.
        var order: [String] = []
        /// The sessions on screen there.
        var shown: [String] = []
        /// The file that lies over them.
        var top: String?
        /// The file opened by one click: the next one takes its place.
        var preview: String?
        /// What the person looked at, the last one at the end.
        var recent: [String] = []

        var files: [String] { order.filter(FileID.isFile) }
    }

    var slots: [Slot] = []

    var files: [String] { slots.flatMap(\.files) }
    func slot(of id: String) -> Int? { slots.firstIndex { $0.order.contains(id) } }

    /// The halves are others now, or show other sessions: the files go along with the half they were opened in.
    /// `groups` are the sessions above each half, `shown` those on screen. `moved`: the session that the person closes, or takes to another place.
    mutating func follow(_ groups: [[String]], shown: [[String]], moved: String? = nil) {
        guard !groups.isEmpty, groups.count == shown.count else { return }
        let homes = Desk.match(slots, groups, shown, moved)
        var next: [Slot] = []
        for g in groups.indices {
            var slot = homes[g].map { slots[$0] } ?? Slot()
            if !slot.shown.isEmpty, Set(slot.shown) != Set(shown[g]) {
                // Another session came on screen there: the person wants to see it. But not when the one below the file was
                // closed or taken elsewhere: nobody asked for the one that fills its place.
                let hasLeft = slot.shown.allSatisfy { $0 == moved || Session.isSafe($0) && !groups[g].contains($0) }
                if !hasLeft { slot.top = nil }
            }
            slot.order = Desk.woven(slot.order, groups[g])
            slot.shown = shown[g]
            next.append(slot)
        }
        // The files of a half that is gone go where its sessions went.
        for (o, old) in slots.enumerated() where !homes.contains(o) && !old.files.isEmpty {
            let own = Set(old.order), to = groups.indices.max { a, b in
                let (x, y) = (own.intersection(groups[a]).count, own.intersection(groups[b]).count)
                return x == y ? abs(a - o) > abs(b - o) : x < y
            }!
            next[to].order += old.files.filter { !next[to].order.contains($0) }
            next[to].recent = old.recent.filter(FileID.isFile) + next[to].recent
        }
        if next != slots { slots = next }
    }

    /// For each half the slot it was: the choice that keeps the most tabs together.
    private static func match(_ slots: [Slot], _ groups: [[String]], _ shown: [[String]], _ moved: String?) -> [Int?] {
        // What is on screen tells a half better than any number of tabs; what is being moved tells nothing.
        func score(_ o: Int, _ g: Int) -> Int {
            Set(slots[o].order).intersection(groups[g]).filter { $0 != moved }.count * 10 + (slots[o].shown.contains { $0 != moved && shown[g].contains($0) } ? 1000 : 0) + (o == g ? 1 : 0)
        }
        var best: (sum: Int, homes: [Int?]) = (-1, [])
        func go(_ g: Int, _ sum: Int, _ homes: [Int?]) {
            guard g < groups.count else { if sum > best.sum { best = (sum, homes) }; return }
            for o in slots.indices where !homes.contains(o) { go(g + 1, sum + score(o, g), homes + [o]) }
            if slots.count - homes.compactMap({ $0 }).count < groups.count - g { go(g + 1, sum, homes + [nil]) }
        }
        go(0, 0, [])
        return best.homes
    }

    /// The sessions in their own order, each file after the tab it stood after.
    static func woven(_ old: [String], _ sessions: [String]) -> [String] {
        var out = sessions
        for (i, id) in old.enumerated() where FileID.isFile(id) {
            let left = old[..<i].last { out.contains($0) }.flatMap { out.firstIndex(of: $0) }
            out.insert(id, at: left.map { $0 + 1 } ?? 0)
        }
        return out
    }

    private mutating func wake(_ id: String, in g: Int) {
        slots[g].recent = slots[g].recent.filter { $0 != id }.suffix(40) + [id]
    }

    /// Opens a file over half `g`, or brings it there. `isLook`: only a look, by one click. Returns the file whose place it took.
    @discardableResult mutating func open(_ id: String, in g: Int, isLook: Bool) -> String? {
        guard slots.indices.contains(g) else { return nil }
        var gone: String?
        if let from = slot(of: id), from != g { take(id) } 
        if slots[g].order.contains(id) {
            if !isLook, slots[g].preview == id { slots[g].preview = nil }
        } else {
            if isLook, let was = slots[g].preview, let at = slots[g].order.firstIndex(of: was) {
                slots[g].order[at] = id
                slots[g].recent.removeAll { $0 == was }
                gone = was
            } else {
                let beside = slots[g].top ?? slots[g].shown.first
                let at = beside.flatMap { slots[g].order.firstIndex(of: $0) }.map { $0 + 1 } ?? slots[g].order.count
                slots[g].order.insert(id, at: at)
            }
            if isLook { slots[g].preview = id }
        }
        if slots[g].top == nil, let session = slots[g].shown.first { wake(session, in: g) }
        slots[g].top = id
        wake(id, in: g)
        return gone
    }

    /// It stays when the next file is looked at.
    mutating func pin(_ id: String) {
        for g in slots.indices where slots[g].preview == id { slots[g].preview = nil }
    }

    /// The session of half `g` comes to light again.
    mutating func uncover(_ g: Int) {
        guard slots.indices.contains(g) else { return }
        slots[g].top = nil
        if let session = slots[g].shown.first { wake(session, in: g) }
    }

    /// Closes a file: what the person looked at before it comes back.
    mutating func take(_ id: String) {
        for g in slots.indices where slots[g].order.contains(id) {
            slots[g].order.removeAll { $0 == id }
            slots[g].recent.removeAll { $0 == id }
            if slots[g].preview == id { slots[g].preview = nil }
            guard slots[g].top == id else { continue }
            let last = slots[g].recent.last { !FileID.isFile($0) || slots[g].order.contains($0) }
            slots[g].top = last.flatMap { FileID.isFile($0) ? $0 : nil }
        }
    }

    /// A tab was moved: `ids` is the new order of every tab above half `g`.
    mutating func reorder(_ ids: [String], in g: Int) {
        guard slots.indices.contains(g) else { return }
        slots[g].order = ids + slots[g].files.filter { !ids.contains($0) }
    }

    /// A new session has its name now, or another number.
    mutating func rename(session old: String, to new: String) {
        func change(_ ids: [String]) -> [String] { ids.filter { $0 != new }.map { $0 == old ? new : $0 } }
        for g in slots.indices where slots[g].order.contains(old) {
            (slots[g].order, slots[g].shown, slots[g].recent) = (change(slots[g].order), change(slots[g].shown), change(slots[g].recent))
        }
    }

    /// The halves of before are there again: each file that is still open goes back to its own.
    mutating func returned(to old: Desk) {
        for (g, was) in old.slots.enumerated() where slots.indices.contains(g) {
            for id in was.files where files.contains(id) && slot(of: id) != g { take(id); slots[g].order.append(id) }
            slots[g].order = Desk.woven(was.order.filter { !FileID.isFile($0) || slots[g].order.contains($0) } + slots[g].files.filter { !was.order.contains($0) }, slots[g].order.filter { !FileID.isFile($0) })
            if slots[g].top == nil, let top = was.top, slots[g].order.contains(top) { slots[g].top = top }
        }
    }

    /// The file has another name or place now.
    mutating func rename(_ change: (String) -> String?) {
        func new(_ id: String) -> String { FileID.path(id).flatMap(change).map(FileID.of) ?? id }
        for g in slots.indices {
            slots[g].order = slots[g].order.map(new)
            slots[g].recent = slots[g].recent.map(new)
            slots[g].top = slots[g].top.map(new)
            slots[g].preview = slots[g].preview.map(new)
        }
    }
}
