import AppKit

enum Action {
    case new, beside, left, right
    /// At the other end of the bar: the files of the session's folder.
    case files

    /// Those above the half where the person works.
    /// The first one goes away in split view, and the others keep their places: a second press there must not hit another.
    static let all: [Action] = [.beside, .new, .left, .right]

    func hint(isSplit: Bool) -> String {
        switch self {
        case .files: "Fișierele sesiunii (⇧⌘E)"
        case .new: isSplit ? "Sesiune nouă în jumătatea asta" : "Sesiune nouă"
        case .beside: isSplit ? "O singură sesiune: cea în care lucrezi" : "Vezi tab-ul vecin alăturat"
        case .left: isSplit ? "Mută jumătatea asta la stânga" : "Mută tab-ul la stânga"
        case .right: isSplit ? "Mută jumătatea asta la dreapta" : "Mută tab-ul la dreapta"
        }
    }
}

enum Hit: Equatable {
    case tab(String)
    case close(String)
    case action(Action)
}

/// Where each tab and button stands: the drawing and the mouse read the same numbers.
struct Layout {
    static let widest: CGFloat = 230
    static let narrowest: CGFloat = 104
    /// In a half with no room for that: a few letters and the ×.
    static let thinnest: CGFloat = 84
    static let button: CGFloat = 30
    static let closeRoom: CGFloat = 28
    /// Always free beside the buttons, so that the window can be taken there.
    static let grab: CGFloat = 18
    /// For the button of the explorer.
    static let lead: CGFloat = 36

    struct Placed: Equatable { var tab: Tab; var frame: CGRect; var group: Int }

    var tabs: [Placed] = []
    var actions: [(action: Action, frame: CGRect)] = []
    /// The strip each group may take; past it its tabs are cut and scroll.
    var rooms: [CGRect] = []
    /// How far each group can scroll.
    var furthest: [CGFloat] = []
    /// Nothing is drawn here: the app's own buttons of the half where the person works show through, and take the clicks.
    var gap: CGRect?

    /// `starts` says where each half begins, `scroll` how far each group has moved. The buttons stand above the half
    /// where the person works, `active`, as in an editor. `own` is the room of the app's buttons at the end of that half,
    /// and the last half goes on `past` the end of the bar.
    init(groups: [[Tab]], starts: [CGFloat] = [0], active: Int? = nil, lead: CGFloat = 0, own: CGFloat = 0, past: CGFloat = 0, size: CGSize, scroll: [CGFloat] = [], measure: (String) -> CGFloat) {
        let active = active.flatMap { groups.indices.contains($0) ? $0 : nil } ?? groups.count - 1
        for (g, list) in groups.enumerated() {
            let from = min(size.width, max(lead, starts.indices.contains(g) ? starts[g] : 0))
            var to = g + 1 < groups.count ? min(size.width, max(from, starts[g + 1])) : size.width
            if g == active {
                let end = to, before = max(from, (g + 1 < groups.count ? end : end + past) - own)
                // A tab that can be read and closed comes first: where there is no room beside the app's buttons, they stay covered.
                let isOpen = own > 0 && before - from >= Layout.thinnest + Layout.grab
                if isOpen {
                    to = before
                    gap = CGRect(x: to, y: 0, width: end - to, height: size.height)
                }
                // The app has its own square for one session alone. In a very narrow half only the button for a new session
                // stays, or none: the menu has them all.
                let all = isOpen && groups.count > 1 ? Action.all.filter { $0 != .beside } : Action.all
                let alone = CGFloat(Layout.button + 12 + Layout.grab) + Layout.thinnest
                let shown: [Action] = to - from >= CGFloat(all.count) * Layout.button + 130 ? all : isOpen && to - from < alone ? [] : [.new]
                let stand = shown.isEmpty ? to : max(from, to - CGFloat(shown.count) * Layout.button - 12)
                actions = shown.enumerated().map { i, action in
                    (action, CGRect(x: stand + 6 + CGFloat(i) * Layout.button, y: (size.height - 26) / 2, width: Layout.button - 2, height: 26))
                }
                to = max(from, stand - Layout.grab)
            }
            let room = CGRect(x: from, y: 0, width: to - from, height: size.height)
            rooms.append(room)
            let wants = list.map { min(Layout.widest, max(Layout.narrowest, measure($0.title) + 34 + Layout.closeRoom)) }
            let cap = Layout.cap(wants, room: room.width)
            let over = max(0, wants.reduce(0) { $0 + min($1, cap) } - room.width)
            furthest.append(over)
            var x = room.minX - (scroll.indices.contains(g) ? min(max(0, scroll[g]), over) : 0)
            for (tab, want) in zip(list, wants) {
                let frame = CGRect(x: x, y: 0, width: min(want, cap), height: size.height)
                tabs.append(Placed(tab: tab, frame: frame, group: g))
                x = frame.maxX
            }
        }
    }

    mutating func addFiles(_ size: CGSize) { actions.append((.files, CGRect(x: 5, y: (size.height - 26) / 2, width: Layout.button - 2, height: 26))) }

    /// The widest a tab may be so that all fit: short titles keep their size.
    static func cap(_ wants: [CGFloat], room: CGFloat) -> CGFloat {
        var cap = widest
        let narrowest = min(narrowest, max(thinnest, room))
        while cap > narrowest && wants.reduce(0, { $0 + min($1, cap) }) > room { cap -= 1 }
        return cap
    }

    func hit(_ point: CGPoint) -> Hit? {
        // Over the whole height, as the tabs: at the very top of a screen the mouse is thrown up against its end.
        if let one = actions.first(where: { point.x >= $0.frame.minX - 1 && point.x < $0.frame.maxX + 1 }) { return .action(one.action) }
        guard let one = tabs.first(where: { $0.frame.intersection(rooms[$0.group]).contains(point) }) else { return nil }
        return point.x > one.frame.maxX - Layout.closeRoom && canClose(one) ? .close(one.tab.id) : .tab(one.tab.id)
    }

    /// A tab cut off at the left has no ×: a click on what is left of it must bring it back, not close it.
    func canClose(_ one: Placed) -> Bool { one.frame.maxX - rooms[one.group].minX > Layout.closeRoom + 24 }

    func group(at x: CGFloat) -> Int { rooms.lastIndex { x >= $0.minX } ?? 0 }

    /// The order of all tabs (`ids`) after `id` is dropped at `x` among the tabs of `group`.
    func order(_ ids: [String], dropping id: String, at x: CGFloat, in group: Int) -> [String] {
        let others = tabs.filter { $0.group == group && $0.tab.id != id }
        var next = ids.filter { $0 != id }
        if let before = others.first(where: { x < $0.frame.midX }), let at = next.firstIndex(of: before.tab.id) {
            next.insert(id, at: at)
        } else if let last = others.last, let at = next.firstIndex(of: last.tab.id) {
            next.insert(id, at: at + 1)
        } else {
            return ids
        }
        return next
    }

    /// Where a tab from another group would come in.
    func gap(for id: String, at x: CGFloat, in group: Int) -> CGFloat {
        let others = tabs.filter { $0.group == group && $0.tab.id != id }
        let edge = others.first { x < $0.frame.midX }?.frame.minX ?? others.last?.frame.maxX ?? rooms[group].minX
        return min(max(edge, rooms[group].minX), rooms[group].maxX - 2)
    }

    /// How far the group of `id` must stand scrolled so that `id` shows whole.
    func scroll(toShow id: String, from scroll: CGFloat) -> (group: Int, by: CGFloat)? {
        guard let one = tabs.first(where: { $0.tab.id == id }) else { return nil }
        let room = rooms[one.group]
        let by = one.frame.minX < room.minX ? one.frame.minX - room.minX : max(0, min(one.frame.maxX - room.maxX, one.frame.minX - room.minX))
        return (one.group, min(max(0, scroll + by), furthest[one.group]))
    }
}

func nudge(_ ids: [String], _ id: String, by step: Int) -> [String] {
    guard let from = ids.firstIndex(of: id), ids.indices.contains(from + step) else { return ids }
    var next = ids
    next.swapAt(from, from + step)
    return next
}

/// Where the bar stands: over the empty part of the window's own title row, whatever the size of the window, so that
/// the names of the sessions are there once and not twice.
enum Seat {
    static let titleRow: CGFloat = 44
    /// The app's own buttons at the right end of each half's title row, 32 points each: the session rail with its cards
    /// (context, connectors, changes), share, fill the window, side panel. With one view there is no third one, and the
    /// first 32 points are an empty part of the title row: the bar's own buttons then stand still when a half opens.
    static let own: CGFloat = 136
    /// The window's round corner.
    static let corner: CGFloat = 12
    /// With no sidebar: the window's three round buttons and the app's own beside them.
    static let leftKept: CGFloat = 180

    /// In AppKit's own way of counting, from below. Only the screen that holds the window's title row counts.
    static func isAtTop(_ window: NSRect, of screens: [NSRect]) -> Bool {
        let row = NSRect(x: window.minX, y: window.maxY - titleRow, width: window.width, height: titleRow)
        return screens.contains { abs($0.maxY - window.maxY) < 1 && $0.intersects(row) }
    }

    /// The thin bright edge of the window above the bar and the app's own line under it stay whole. But at the very top of
    /// a screen the mouse is thrown up against its end, and must hit a tab there.
    static func of(window: CGRect, sidebar: CGFloat, isSidebarHidden: Bool, isAtTop: Bool = false) -> CGRect {
        let left = isSidebarHidden ? leftKept : sidebar, edge: CGFloat = isAtTop ? 0 : 1
        return CGRect(x: window.minX + left, y: window.minY + edge, width: max(200, window.width - left - corner), height: titleRow - edge)
    }
}

/// The lines the person can drag inside the window. The app does not tell where they stand, so the bar watches the drag,
/// by the app's own rules; what it misses comes from `LayoutStore`.
struct Edges: Equatable {
    static let sidebars: ClosedRange<CGFloat> = 200...420
    static let narrowest: CGFloat = 360
    /// A closed sidebar leaves this strip of icons.
    static let rail: CGFloat = 53
    /// The app lets no half become narrower.
    static let least: CGFloat = 320

    /// The width that the Claude app gives its sidebar before anybody has pulled it.
    nonisolated(unsafe) static var usualSidebar: CGFloat = 288
    var sidebar = Edges.usualSidebar
    /// Where two halves meet, as a part of the chat's width.
    private(set) var cuts: [CGFloat] = [0.5]

    enum Line: Equatable { case sidebar, cut(Int) }

    /// How much of the window stands before the chat.
    func side(isHidden: Bool) -> CGFloat { isHidden ? Edges.rail : sidebar }

    /// Where the columns meet; equal parts until the person drags a line, and again when their number changes, as in the app.
    func inner(_ count: Int) -> [CGFloat] { cuts.count == count - 1 ? cuts : Edges.equal(count) }
    private static func equal(_ count: Int) -> [CGFloat] { (1..<max(1, count)).map { CGFloat($0) / CGFloat(count) } }
    /// As the app does at a double click on a line.
    mutating func even() { cuts = Edges.equal(cuts.count + 1) }
    mutating func restore(_ old: [CGFloat]) {
        if !old.isEmpty, zip([0] + old, old + [1]).allSatisfy({ $0 < $1 }) { cuts = old }
    }
    mutating func fit(_ count: Int) { cuts = inner(count) }

    /// What the app itself has written down.
    mutating func heed(_ kept: Kept, columns: Int) {
        if let width = kept.sidebar, Edges.sidebars.contains(width) { sidebar = width }
        guard columns > 1, let weights = kept.weights else { return }
        guard weights.count == columns, weights.allSatisfy({ $0.isFinite && $0 > 0 }) else { return cuts = Edges.equal(columns) }
        let sum = weights.reduce(0, +)
        var at = 0.0
        let next = weights.dropLast().map { one -> CGFloat in at += one; return at / sum }
        // The same but for the last digits: nothing moves.
        if next.count != cuts.count || zip(next, cuts).contains(where: { abs($0 - $1) > 0.0004 }) { cuts = next }
    }

    /// As the app draws them in a chat of this width: a half that would be too narrow takes from the others.
    static func drawn(_ cuts: [CGFloat], width: CGFloat) -> [CGFloat] {
        let parts = zip([0] + cuts, cuts + [1]).map { $1 - $0 }
        guard width > 0 else { return cuts }
        let least = Edges.least / width, room = 1 - least * CGFloat(parts.count)
        guard parts.contains(where: { $0 < least - 1e-6 }) else { return cuts }
        guard room > 0 else { return equal(parts.count) }
        let over = parts.map { max(0, $0 - least) }, sum = over.reduce(0, +)
        var at: CGFloat = 0
        return over.dropLast().map { at += least + room * $0 / sum; return at }
    }

    /// The line under the mouse, when a press lands on one below the title row.
    func line(at p: CGPoint, window: CGRect, columns: Int, isSidebarHidden: Bool) -> Line? {
        guard window.contains(p), p.y > window.minY + Seat.titleRow else { return nil }
        if abs(p.x - window.minX - side(isHidden: isSidebarHidden)) <= 5 { return .sidebar }
        let all = halves(columns, window: window, bar: .zero, edges: self, isSidebarHidden: isSidebarHidden)
        return all.dropFirst().firstIndex { (-5...8).contains(p.x - $0.minX) }.map { .cut($0 - 1) }
    }

    /// The mouse took the line at `from`, a few points beside it perhaps, and let it go at `x`.
    /// False when only the app knows what became of it: a sidebar pulled that far closes, or stops at its least width.
    @discardableResult mutating func drag(_ line: Line, from: CGFloat? = nil, to x: CGFloat, window: CGRect, isSidebarHidden: Bool) -> Bool {
        let left = window.minX + side(isHidden: isSidebarHidden), width = window.maxX - left
        switch line {
        case .sidebar:
            let next = (isSidebarHidden ? 0 : sidebar) + x - (from ?? left)
            guard next >= Edges.sidebars.lowerBound else { return false }
            sidebar = min(next, Edges.sidebars.upperBound)
        case .cut(let i):
            guard cuts.indices.contains(i), width > 0 else { return true }
            var next = Edges.drawn(cuts, width: width)
            let (low, high) = (i > 0 ? next[i - 1] : 0, i + 1 < next.count ? next[i + 1] : 1)
            let least = min(Edges.least / width, (high - low) / 2)
            next[i] = min(max(next[i] + (x - (from ?? left + next[i] * width)) / width, low + least), high - least)
            cuts = next
        }
        return true
    }
}

/// The halves of the chat, from left to right, below the bar and beside the sidebar.
func halves(_ count: Int, window: CGRect, bar: CGRect, edges: Edges, isSidebarHidden: Bool) -> [CGRect] {
    let left = window.minX + edges.side(isHidden: isSidebarHidden)
    let top = max(window.minY + Seat.titleRow, bar.maxY)
    let width = max(1, window.maxX - left)
    let cuts = [0] + Edges.drawn(edges.inner(max(1, count)), width: width) + [1]
    return (0..<max(1, count)).map { CGRect(x: left + cuts[$0] * width, y: top, width: (cuts[$0 + 1] - cuts[$0]) * width, height: window.maxY - top) }
}

/// What the mouse means over the chat: near an edge, or over the line between two halves, a new half comes there; in the
/// middle of a half the tab joins that half. With one view, the left or the right part is taken.
func dropZone(at p: CGPoint, of columns: [CGRect]) -> (drop: Drop, frame: CGRect)? {
    guard let c = columns.firstIndex(where: { $0.contains(p) }) else { return nil }
    let one = columns[c]
    func part(_ from: CGFloat, _ to: CGFloat) -> CGRect { CGRect(x: from, y: one.minY, width: to - from, height: one.height) }
    if columns.count == 1 {
        return p.x < one.midX ? (.beside(0, .left), part(one.minX, one.midX)) : (.beside(0, .right), part(one.midX, one.maxX))
    }
    let edge = one.width * 0.3
    if p.x < one.minX + edge {
        return (.beside(c, .left), part(c > 0 ? one.minX - columns[c - 1].width * 0.3 : one.minX, one.minX + edge))
    }
    if p.x > one.maxX - edge {
        return (.beside(c, .right), part(one.maxX - edge, c + 1 < columns.count ? one.maxX + columns[c + 1].width * 0.3 : one.maxX))
    }
    return (.into(c), one)
}
