import AppKit

/// A panel that is never on screen, and the one keyboard of a pretend Mac.
final class PretendCover: Cover {
    static weak var holder: PretendCover?
    var isSeen = false
    static func handOver() { let old = holder; holder = nil; old?.lose() }
    override var isVisible: Bool { isSeen }
    override var isKeyWindow: Bool { PretendCover.holder === self }
    override var isOnActiveSpace: Bool { true }
    override func orderOut(_ sender: Any?) { isSeen = false; if isKeyWindow { PretendCover.handOver() } }
    override func makeKey() {
        guard isSeen, !isKeyWindow else { return }
        PretendCover.handOver()
        PretendCover.holder = self
        onFocus()
    }
}

/// The window of Claude with its halves, and a person who clicks and types in it.
@MainActor final class PretendDesk {
    let bench = Workbench(PretendCover.self)
    var groups: [[String]], shown: [String], cursor = 0
    /// A half that fills the window.
    var wide: Int?
    var isFront = true, isCode = true, isElsewhere = false
    /// The bar is at work.
    var isBusy = false
    var dice: Random
    private var count = 0

    init(_ dice: Random) {
        self.dice = dice
        groups = [[PretendDesk.name(1), PretendDesk.name(2)], [PretendDesk.name(3)]]
        shown = [PretendDesk.name(1), PretendDesk.name(3)]
        count = 3
        bench.changed = { [unowned self] in show() }
        bench.isInFront = { [unowned self] in isFront }
        bench.activate = { [unowned self] in comes() }
        bench.goTo = { [unowned self] in if $0 != cursor { link($0) } }
        bench.bringUp = { [unowned self] id in
            guard let g = bench.desk.slot(of: id), !isCode || wide != nil && wide != g else { return }
            link(g)
        }
        show()
    }

    static func name(_ i: Int) -> String { "local_\(i)" }
    /// A × on the only session of half `g`: the bar tries, and Claude lets it or does not.
    func close(_ g: Int, isRefused: Bool) -> String {
        let was = (groups, shown, cursor)
        bench.closing = bench.desk
        isBusy = true
        groups.remove(at: g); shown.remove(at: g); cursor = min(cursor, shown.count - 1); show()
        if isRefused { (groups, shown, cursor) = was; show() }
        isBusy = false; show()
        return bench.desk.slots.map { "\($0.files.map { ($0 as NSString).lastPathComponent }.sorted())" }.joined(separator: " ")
    }
    func roll(_ n: Int) -> Int { Int.random(in: 0..<n, using: &dice) }
    var seen: [Int] { wide.map { [$0] } ?? Array(groups.indices) }

    func show() {
        if isCode { bench.follow(groups, shown: shown.map { [$0] }, cursor: cursor, isOwn: isBusy) }
        place()
    }
    func place() {
        guard isCode else { return bench.hideAll() }
        let halves = seen.map { (slot: $0, frame: CGRect(x: 300 + $0 * 400, y: 44, width: 390, height: 700)) }
        bench.place(halves, sidebar: CGRect(x: 4, y: 43, width: 240, height: 700), look: .dark, cocoa: { $0 }) { panel, _ in (panel as! PretendCover).isSeen = true }
    }

    /// The bar opens a link: the app brings the half on screen, puts its cursor there, and may take the keyboard for it.
    func link(_ g: Int) {
        isBusy = true
        (cursor, isCode) = (g, true)
        if wide != nil, wide != g { wide = nil }
        show()
        if !isFront { comes() }
        if roll(2) == 0 { PretendCover.handOver() }
        bench.heard(shown[g], isOwn: true)
        isBusy = false
        show()
    }
    func comes() { (isFront, isElsewhere) = (true, false); bench.cameToFront() }

    func file(_ i: Int) -> String { "/nowhere/f\(i).md" }

    /// One thing the person does. Returns its name, and whether they did nothing at all: then the keyboard must stay where it is.
    func act() -> (String, isPassive: Bool) {
        let did = one()
        // They clicked into one of the panels.
        if !did.isPassive, PretendCover.holder != nil { isElsewhere = false }
        return did
    }

    private func one() -> (String, isPassive: Bool) {
        let g = seen[roll(seen.count)], f = file(roll(5)), open = bench.desk.files
        switch roll(24) {
        case 0, 1:
            guard isCode, bench.top(g) == nil else { return ("-", true) }
            PretendCover.handOver()
            (isFront, isElsewhere) = (true, false)
            bench.explorer.leaveName(); bench.leave()
            show()
            cursor = g
            bench.heard(shown[g], isOwn: false)
            show()
            return ("chat \(g)", false)
        case 2:
            guard isCode, bench.top(g) != nil, let cover = bench.covers[g] else { return ("-", true) }
            cover.onTouch(); cover.makeKey()
            return ("into file \(g)", false)
        case 3, 4, 5:
            guard isCode, bench.state.isOpen else { return ("-", true) }
            bench.explorerCover.onTouch(); bench.explorerCover.makeKey()
            let isTwice = roll(3) == 0
            bench.openFile(f, isLook: true, isBeside: false)
            if isTwice { bench.openFile(f, isLook: false, isBeside: false) }
            return ("list \(f.suffix(5))\(isTwice ? " twice" : "")", false)
        case 6:
            guard let id = open.randomElement(using: &dice) else { return ("-", true) }
            bench.close(id)
            return ("× \(id.suffix(5))", false)
        case 7, 8:
            let to = roll(groups.count), id = groups[to].randomElement(using: &dice)!
            if shown[to] == id { bench.uncover(to) } else { bench.leave(); Cover.giveBack() }
            shown[to] = id
            link(to)
            return ("tab \(id) of \(to)", false)
        case 9, 10:
            guard let id = open.randomElement(using: &dice) else { return ("-", true) }
            bench.select(id)
            return ("tab \(id.suffix(5))", false)
        case 11, 12:
            guard isCode else { return ("-", true) }
            let isOpen = bench.state.isOpen
            bench.setExplorer(!isOpen)
            if !isOpen { bench.focusExplorer() }
            return (isOpen ? "list closed" : "list opened", false)
        case 13:
            guard isFront else { return ("-", true) }
            isFront = false
            if roll(2) == 0 { PretendCover.handOver(); bench.wentToBack() } else { bench.wentToBack(); PretendCover.handOver() }
            show()
            return ("away", false)
        case 14:
            if isElsewhere { comes(); return ("the other window is closed", false) }
            guard !isFront else { return ("-", true) }
            if roll(3) == 0 {
                (isFront, isElsewhere) = (true, true)
                bench.cameElsewhere()
                return ("back, in another window", false)
            }
            comes()
            return ("back", false)
        case 15:
            guard isCode, isFront, !isElsewhere else { return ("-", true) }
            let was = PretendCover.holder
            bench.linePressed(); PretendCover.handOver(); place(); bench.lineReleased()
            return ("a line pulled" + (was != nil && PretendCover.holder !== was ? " LOST" : ""), false)
        case 16:
            guard isFront, !isElsewhere else { return ("-", true) }
            // By a click, or with the keyboard.
            if roll(2) == 0 { bench.leave() }
            if isCode { PretendCover.handOver(); isCode = false } else { isCode = true }
            show()
            return (isCode ? "sessions" : "Chat", false)
        case 17:
            guard isCode else { return ("-", true) }
            isBusy = true
            if groups.count > 1, roll(2) == 0 {
                let at = bench.active
                (groups, shown, cursor, wide) = ([groups[at] + groups.enumerated().filter { $0.offset != at }.flatMap(\.element)], [shown[at]], 0, nil)
                show()
                bench.heard(shown[0], isOwn: true)
                isBusy = false
                return ("one view", false)
            }
            if groups.count == 1, groups[0].count > 1 {
                let id = groups[0].first { $0 != shown[0] }!
                groups[0].removeAll { $0 == id }
                (groups, shown, cursor) = (groups + [[id]], shown + [id], 1)
                bench.moved = id; show(); bench.moved = nil
                bench.uncover(1)
                bench.heard(id, isOwn: true)
                isBusy = false
                return ("\(id) beside", false)
            }
            (groups, shown, cursor) = (groups.reversed(), shown.reversed(), groups.count - 1 - cursor)
            wide = wide.map { groups.count - 1 - $0 }
            show()
            isBusy = false
            return ("halves change places", true)
        case 18:
            guard isCode, isFront, groups.count > 1, bench.top(g) == nil else { return ("-", true) }
            PretendCover.handOver(); bench.leave(); cursor = g
            wide = wide == nil ? g : nil
            show()
            return ("wide \(wide.map(String.init) ?? "no")", false)
        case 19:
            count += 1
            groups[roll(groups.count)].append(PretendDesk.name(count))
            isBusy = roll(2) == 0
            show()
            isBusy = false
            return ("a new tab", true)
        case 20:
            guard isCode else { return ("-", true) }
            if let file = bench.top(g) { bench.select(file) } else { bench.uncover(g); if g != cursor { link(g) } }
            return ("empty place \(g)", false)
        case 21:
            guard isCode, isFront, PretendCover.holder != nil else { return ("-", true) }
            let one = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
            _ = PretendCover.holder!.onKey(one)
            return ("⌘W", false)
        case 22:
            guard isCode, let id = groups[cursor].randomElement(using: &dice) else { return ("-", true) }
            // A click on a notification: the app goes there by itself.
            guard id != shown[cursor] else { return ("-", true) }
            PretendCover.handOver()
            (isFront, isElsewhere) = (true, false)
            shown[cursor] = id
            if wide != nil { wide = cursor }
            show()
            bench.heard(id, isOwn: false)
            return ("the app goes to \(id)", false)
        default:
            place(); bench.checkDisk(); show()
            if roll(2) == 0 { bench.heard(shown[cursor], isOwn: true) }
            return ("time", true)
        }
    }

    var keyboard: String {
        guard isFront else { return PretendCover.holder == nil ? "away" : "panel while away" }
        if isElsewhere { return PretendCover.holder == nil ? "another window" : "taken from another window" }
        guard let holder = PretendCover.holder else { return "chat" }
        if holder === bench.explorerCover { return "list" }
        return (holder.page as? FilePage)?.path ?? "an empty panel"
    }

    /// What is wrong now, or nil.
    func fault(before: String, isPassive: Bool, _ name: String) -> String? {
        let now = keyboard
        if isPassive, now != before { return "the keyboard went by itself from \(before) to \(now)" }
        if name == "a line pulled", before == "list" || before == "chat", now != before { return "a pulled line took the keyboard from \(before) to \(now)" }
        if name.hasSuffix("LOST") { return "the keyboard is not back where it was" }
        if now == "panel while away" || now == "taken from another window" || now == "an empty panel" { return now }
        guard isCode else { return nil }
        for (g, cover) in bench.covers {
            let should = seen.contains(g) ? bench.top(g) : nil
            if cover.isVisible != (should != nil) { return "the panel of half \(g) is \(cover.isVisible ? "" : "not ")there" }
            if let should, cover.page !== bench.pages[should] || cover.page?.window !== cover { return "the panel of half \(g) shows something else" }
        }
        for g in seen where bench.top(g) != nil && bench.covers[g] == nil { return "no panel over half \(g)" }
        guard isFront, !isElsewhere else { return nil }
        if let want = bench.wantsKey { return "a wish for the keyboard stays: \(want)" }
        let file = bench.current.flatMap(FileID.path)
        if now == "chat", let file { return "what is typed goes under \(file)" }
        if now == "list" { return bench.state.isOpen ? nil : "the list has the keyboard and is closed" }
        if now != "chat", now != file { return "the keyboard is in \(now), the bar says \(file ?? "chat")" }
        if name.hasPrefix("list "), !name.hasSuffix("twice"), name != "list closed", name != "list opened" { return "a look from the list took the keyboard: \(now)" }
        return nil
    }
}

@_optimize(none) @MainActor func keyTests(_ check: (String, Bool, Any) -> Void) async {
    let old = Cover.handBack
    Cover.handBack = { PretendCover.handOver() }
    defer { Cover.handBack = old }
    for half in 0...1 {
        func desk() -> PretendDesk {
            let one = PretendDesk(Random(seed: 1))
            (one.groups, one.shown) = ([["local_1"], ["local_2"], ["local_3"]], ["local_1", "local_2", "local_3"]); one.show()
            one.bench.openFile("/nowhere/x.md", isLook: false, isBeside: false)
            if half == 1 { one.bench.move(FileID.of("/nowhere/x.md"), to: 1) }
            return one
        }
        let one = desk(), was = one.bench.desk.slots.map { "\($0.files.map { ($0 as NSString).lastPathComponent }.sorted())" }.joined(separator: " ")
        let after = one.close(half, isRefused: true)
        check("a × that is refused leaves the file over half \(half + 1)", after == was && was.contains("x.md"), "\(was) → \(after)")
        let two = desk().close(half, isRefused: false)
        check("a × that works gives the file to the half beside", two.contains("x.md") && two.components(separatedBy: "[").count == 3, two)
    }
    var bad: [String] = [], acts = 0
    var seeds = Random(seed: UInt64(ProcessInfo.processInfo.environment["SEED"] ?? "1")! &* 7919 &+ 5)
    for day in 0..<400 {
        PretendCover.handOver()
        let desk = PretendDesk(Random(seed: seeds.next()))
        var trail: [String] = []
        for _ in 0..<40 {
            let before = desk.keyboard, did = desk.act()
            if did.0 == "-" { continue }
            acts += 1
            trail.append(did.0)
            if let fault = desk.fault(before: before, isPassive: did.isPassive, did.0) {
                bad.append("day \(day): \(fault), after " + trail.suffix(9).joined(separator: " | "))
                break
            }
        }
        await Task.yield()
        if bad.count > 5 { break }
    }
    check("400 random days at the keyboard: it is always where the person looks, and never leaves by itself", bad.isEmpty, "\n     " + bad.joined(separator: "\n     "))
    print("     \(acts) things done with the files")
}
