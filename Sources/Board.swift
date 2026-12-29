import Foundation

/// The tabs above one column of the window, as in an editor: a column shows one of its tabs, the others wait behind it.
struct Group: Codable, Equatable {
    /// Sessions only. Their order on the bar is kept elsewhere.
    var tabs: [String] = []
    /// What the column shows, from top to bottom: nearly always one.
    var shown: [String]
    /// A tab that belongs to no group stands here.
    var isMain = false
}

enum Side: Int { case left, right }

/// Where a tab is dropped: among the tabs of a group, or as a new column beside it.
enum Drop: Equatable {
    case into(Int)
    case beside(Int, Side)
}

/// How the window stands, or how the person wants it: columns from left to right, each with its tabs.
struct Board: Codable, Equatable {
    var groups: [Group] = []
    /// Where the cursor is, or must go.
    var focus: String?

    var shown: [String] { groups.flatMap(\.shown) }
    var main: Int { groups.firstIndex(where: \.isMain) ?? 0 }

    func group(of key: String) -> Int {
        groups.firstIndex { $0.shown.contains(key) } ?? groups.firstIndex { $0.tabs.contains(key) } ?? main
    }

    /// `order` is every tab as it stands on the bar.
    func members(_ g: Int, in order: [String]) -> [String] { order.filter { group(of: $0) == g } }

    /// Every tab gets a group, and only tabs that are on the bar stay in one.
    func filled(_ order: [String]) -> Board {
        guard !order.isEmpty, !groups.isEmpty else { return self }
        var next = self
        for g in groups.indices { next.groups[g].tabs = order.filter { Session.isSafe($0) && group(of: $0) == g } }
        return next
    }

    /// Makes a tab part of one group only.
    private mutating func settle(_ key: String, in g: Int) {
        if key == Pane.mainDraft { for i in groups.indices { groups[i].isMain = i == g } }
        guard Session.isSafe(key) else { return }
        for i in groups.indices where i != g { groups[i].tabs.removeAll { $0 == key } }
        if !groups[g].tabs.contains(key) { groups[g].tabs.append(key) }
    }

    /// A group shows `key`; what it showed before waits behind.
    mutating func show(_ key: String, in g: Int) {
        if !groups[g].shown.contains(key) {
            let at = groups[g].shown.firstIndex { $0 == focus } ?? 0
            settle(groups[g].shown[at], in: g)
            groups[g].shown[at] = key
        }
        settle(key, in: g)
        focus = key
    }

    /// Takes a tab out: its column then shows the next one, and goes when there is none.
    mutating func take(_ key: String, _ order: [String]) {
        let g = group(of: key), all = members(g, in: order)
        groups[g].tabs.removeAll { $0 == key }
        guard let at = groups[g].shown.firstIndex(of: key) else { return }
        let isOn = Set(shown)
        if groups[g].shown.count > 1 {
            groups[g].shown.remove(at: at)
        } else if let next = neighbour(of: key, in: all, where: { !isOn.contains($0) }) {
            groups[g].shown[at] = next
            settle(next, in: g)
            if focus == key { focus = next }
        } else {
            let old = groups.remove(at: g)
            if old.isMain, !groups.isEmpty { groups[0].isMain = true }
        }
        if focus == key { focus = groups.isEmpty ? nil : groups[min(g, groups.count - 1)].shown.first }
    }

    /// What the drop of `key` makes of the window; the same board when it changes nothing.
    func after(_ drop: Drop, of key: String, order: [String]) -> Board {
        var next = self
        switch drop {
        case .into(let wanted):
            // The app shows its new session in the main half only.
            let g = key == Pane.mainDraft ? main : wanted
            guard groups.indices.contains(g) else { return self }
            if group(of: key) == g { next.show(key, in: g); return next }
            let mark = groups[g].shown[0]
            next.take(key, order)
            guard let home = next.groups.firstIndex(where: { $0.shown.contains(mark) }) else { return self }
            next.show(key, in: home)
        case .beside(let g, let side):
            guard groups.indices.contains(g) else { return self }
            let from = group(of: key), count = groups.count
            next.take(key, order)
            // The only tab of a column, dropped at that column's own edge.
            if next.groups.count < count, from == g { return self }
            let at = (next.groups.count < count && from < g ? g - 1 : g) + side.rawValue
            next.groups.insert(Group(shown: [key]), at: at)
            next.settle(key, in: at)
            next.focus = key
            if next.groups.map(\.shown) == groups.map(\.shown) { return self }
        }
        return next
    }

    /// One column, with every tab above it.
    func alone(_ key: String) -> Board {
        var one = Group(tabs: groups.flatMap(\.tabs), shown: [key], isMain: true)
        if Session.isSafe(key), !one.tabs.contains(key) { one.tabs.append(key) }
        return Board(groups: [one], focus: key)
    }

    /// The column with the cursor changes places with the one beside it.
    func moved(_ side: Side) -> Board? {
        let g = focus.map(group) ?? main, to = g + (side == .left ? -1 : 1)
        guard groups.indices.contains(g), groups.indices.contains(to) else { return nil }
        var next = self
        next.groups.swapAt(g, to)
        return next
    }

    /// The same groups over the columns that are really there: whatever the person did in the app itself, each tab keeps its place.
    func matched(to columns: [[String]], main: Int, focus: String?) -> Board {
        var home = [Int?](repeating: nil, count: columns.count)
        var taken = Set<Int>()
        func claim(_ test: (Int, Group) -> Bool) {
            for c in columns.indices where home[c] == nil {
                guard let g = groups.indices.first(where: { !taken.contains($0) && test(c, groups[$0]) }) else { continue }
                home[c] = g
                taken.insert(g)
            }
        }
        claim { !Set(columns[$0]).isDisjoint(with: $1.shown) }
        claim { !Set(columns[$0]).isDisjoint(with: $1.tabs) }
        claim { $0 == main && $1.isMain }
        if groups.count == columns.count { claim { _, _ in true } }
        var next = Board(groups: columns.indices.map { c in
            Group(tabs: home[c].map { groups[$0].tabs } ?? [], shown: columns[c], isMain: c == main)
        }, focus: focus)
        // The tabs of a column that is gone.
        for g in groups.indices where !taken.contains(g) { next.groups[main].tabs += groups[g].tabs }
        for (c, column) in columns.enumerated() { for key in column where Session.isSafe(key) { next.settle(key, in: c) } }
        return next
    }

    /// A new session comes in the place of `old`, which waits behind it.
    mutating func cover(_ old: String, with new: String) {
        guard let g = groups.firstIndex(where: { $0.shown.contains(old) }), let at = groups[g].shown.firstIndex(of: old) else { return }
        settle(old, in: g)
        groups[g].shown[at] = new
        focus = new
    }

    /// The new session has become a session.
    mutating func rename(_ old: String, to new: String) {
        for g in groups.indices {
            guard let at = groups[g].shown.firstIndex(of: old) else { continue }
            groups[g].shown[at] = new
            settle(new, in: g)
        }
        if focus == old { focus = new }
    }
}

/// The tab after `key`, else the one before it.
func neighbour(of key: String, in all: [String], where test: (String) -> Bool) -> String? {
    let at = all.firstIndex(of: key) ?? 0
    return all[min(at + 1, all.count)...].first(where: test) ?? all[..<min(at, all.count)].last(where: test)
}

/// The way from the panes on screen to those that are wanted, with only what the app lets a session do:
/// close a pane it opened, change what the main pane shows, and add a pane at the right end.
struct Route: Equatable {
    var closes: [String] = []
    /// What the main pane must show, when that is something else now.
    var go: String?
    var splits: [String] = []

    /// Nil when there is no way: `isFixed` panes cannot be opened again once they are closed.
    init?(from now: [String], main: Int, to goal: [String], isFixed: (String) -> Bool) {
        var best: (cost: Int, route: Route)?
        for (p, first) in goal.enumerated() where goal.contains(Pane.mainDraft) ? first == Pane.mainDraft : now[main] == first || !isFixed(first) {
            let left = Array(now[..<main]), right = Array(now[(main + 1)...])
            guard Route.isPart(goal[..<p], of: left) else { continue }
            let wanted = goal[(p + 1)...]
            var kept = wanted
            while !Route.isPart(kept, of: right) { kept = kept.dropLast() }
            let closes = left.filter { !goal[..<p].contains($0) } + right.filter { !kept.contains($0) }
            let splits = Array(wanted.dropFirst(kept.count))
            guard !splits.contains(where: isFixed), now[main] == first || !(isFixed(now[main]) && goal.contains(now[main])) else { continue }
            var one = Route()
            (one.closes, one.go, one.splits) = (closes, now[main] == first ? nil : first, splits)
            let cost = closes.count * 2 + splits.count * 2 + (one.go == nil ? 0 : 1)
            if cost < best?.cost ?? .max { best = (cost, one) }
        }
        guard let best else { return nil }
        self = best.route
    }

    private init() {}

    private static func isPart(_ few: ArraySlice<String>, of many: [String]) -> Bool {
        var rest = few
        for one in many where one == rest.first { rest = rest.dropFirst() }
        return rest.isEmpty
    }
}
