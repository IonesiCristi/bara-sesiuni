import Foundation

/// The Claude window, as far as the bar can work it. The tests put a pretend one in its place.
@MainActor protocol Stage: AnyObject {
    func layout() async -> Screen?
    /// Opens a session in the main half, or moves the cursor to the half that shows it already.
    func go(to id: String)
    /// Opens a new session in the main half.
    func goNew()
    /// Session `host`, which must be on screen, puts `id` at the right end. `isFresh`: it was opened a moment ago and may still be waking up.
    func split(_ id: String, from host: String, isFresh: Bool, isWanted: @escaping () -> Bool) async -> HelperLine.Answer
    /// Session `host` closes a half that it opened itself.
    func closeOpened(_ id: String, by host: String, isFresh: Bool, isWanted: @escaping () -> Bool) async -> HelperLine.Answer
    /// Whether the person allowed the app's own menu.
    var canPress: Bool { get }
    /// How many halves the window has room for, side by side.
    var room: Int { get }
    /// True says only that the command was there: the layout tells whether it worked.
    func press(_ command: ClaudeMenu) async -> Bool
    func pause(_ seconds: Double) async
    /// Seconds on a clock that only goes on.
    var time: Double { get }
    func say(_ note: String)
    func askForMenu()
    /// The person can have the halves of before the restart again.
    func offerBack(_ run: @escaping () -> Void)
    /// Whether the person is in the Claude window now.
    var isHere: Bool { get }
    func note(_ text: String)
}

/// Knows how the person wants the window, and takes one step after another until the window is like that. What the person
/// does meanwhile only changes the goal: nothing is left out, and no old step goes on against a new wish.
@MainActor final class Director {
    private unowned let stage: Stage
    private(set) var screen: Screen?
    /// The groups as they are, and as they must become.
    private(set) var board = Board()
    private(set) var goal: Board?
    var draft: Draft?
    /// The new sessions that the bar opened in side halves, by key: each belongs right after the tab it covers.
    private(set) var sprouts: [String: Draft] = [:]
    /// A new session must come in the place of this one, as soon as the window is as the goal says.
    private(set) var seed: String?
    /// Halves that no session may close: without the permission for the menu they stay, and the bar knows it beforehand.
    private var stuck: Set<String> = []
    /// The new session was asked of the app, in the place of `key`. It may come late: after a question, or after another wish.
    private var sowing: (key: String, since: Double, at: Double, isOff: Bool)?
    /// What the app's log names as focused, before the layout says so.
    private(set) var asked: (key: String, at: Date)?
    /// Who opened each half: the app lets only that session close it again.
    private(set) var openers: [String: String] = [:]
    private(set) var job: Task<Void, Never>?

    /// Every new wish has a new number.
    private var wish = 0
    private var since = 0.0
    private var tries: [String: Int] = [:]
    /// Halves that must stay as they are, since they cannot be closed and opened again.
    private var pinned: Set<String> = []
    private var whyPinned: String?
    /// The window before the job: it comes back when the wish cannot be.
    private var before: Board?
    /// What the last new session became.
    private var born: String?
    /// The order that was asked for, when only the app's menu can make it at the end.
    private var unbent: Board?
    /// Only that the tab comes on screen: the rest of the window is not known.
    private(set) var isLoose = false
    /// Sessions whose helper did not answer, and when.
    private var deaf: [String: Double] = [:]
    private var fresh: [String: Double] = [:]
    /// Sessions the bar itself opened: none of them is born from the new session on screen.
    private var sent: Set<String> = []
    /// The session the person was in last: a new one stands beside its tab.
    private var lastHome: String?
    private var visitors: Set<String> = []
    /// The halves of before a restart: the app does not open again what a session opened.
    /// `at` is when the person was first there to see the offer.
    private var lost: (board: Board, at: Double?)?
    /// The last link that went out: the app may not have followed it yet.
    private var link: (key: String, at: Double)?
    /// The log said that no session has the cursor, and the layout does not show that yet.
    private var left: Date?

    /// The tabs as they stand on the bar, by key.
    var tabs: () -> [String] = { [] }
    var sessions: () -> [Session] = { [] }
    var reorder: ([String]) -> Void = { _ in }
    var forget: ([String]) -> Void = { _ in }
    /// The key of a new session is another one now.
    var renamed: (String, String) -> Void = { _, _ in }
    /// The halves of the last run of Claude are coming back.
    var restored: () -> Void = {}
    var changed: () -> Void = {}
    var save: () -> Void = {}

    init(stage: Stage) { self.stage = stage }

    func restore(_ board: Board?, openers: [String: String]?) {
        if let board, !board.groups.isEmpty, !board.groups.contains(where: \.shown.isEmpty) {
            self.board = board
            if board.groups.count > 1 { lost = (board, nil) }
        }
        self.openers = openers ?? [:]
    }

    // MARK: The picture of the window

    /// What the bar shows: the window as it will be in a moment, else as it is.
    var picture: Screen? {
        guard let goal, !isLoose || goal.shown.count == 1 && screen == nil else {
            guard let goal, let focus = goal.focus else { return screen }
            var one = Screen(panes: [Pane(key: focus, col: 0, row: 0, isFocused: true)], askedAt: screen?.askedAt ?? .distantPast)
            one.isSidebarHidden = screen?.isSidebarHidden ?? false
            return one
        }
        var one = Screen(panes: goal.groups.enumerated().flatMap { col, group in
            group.shown.enumerated().map { Pane(key: $1, col: col, row: $0, isFocused: $1 == goal.focus) }
        }, askedAt: screen?.askedAt ?? .distantPast)
        one.isSidebarHidden = screen?.isSidebarHidden ?? false
        return one
    }

    /// The groups that go with the picture.
    var groups: Board { goal ?? live }
    /// The window as it stands, with the cursor where the person has just clicked: the app's log says so before the layout does.
    private var live: Board {
        guard let key = asked?.key, board.shown.contains(key) else { return board }
        var next = board
        next.focus = key
        return next
    }

    @discardableResult func look() async -> Screen? {
        guard let new = await stage.layout() else { return nil }
        apply(new)
        return new
    }

    func apply(_ new: Screen) {
        // An answer that was overtaken by a later one.
        guard new.askedAt >= screen?.askedAt ?? .distantPast else { return }
        let old = screen
        screen = new
        if old != new { stage.note("screen \(new.sketch)") }
        if let asked, new.askedAt > asked.at, new.current == asked.key { self.asked = nil }
        if let left, new.askedAt > left { self.left = nil }
        if new.isCode, let main = new.main {
            if main.isDraft {
                let now = new.askedAt.timeIntervalSince1970 * 1000
                if draft == nil {
                    if goal?.shown.contains(Pane.mainDraft) ?? true { draft = Draft(after: lastHome, since: now, isKept: false) }
                } else if old?.main?.isDraft != true { draft?.since = now }
            } else if let was = draft {
                if let id = main.id, old?.main?.isDraft == true, !sent.contains(id), isBorn(id, since: was.since, in: sessions()) {
                    reorder(order(tabs(), draftBecame: id))
                    board.rename(Pane.mainDraft, to: id)
                    renamed(Pane.mainDraft, id)
                    goal?.rename(Pane.mainDraft, to: id)
                    (draft, born) = (nil, id)
                } else if !was.isKept, goal?.shown.contains(Pane.mainDraft) != true {
                    draft = nil
                }
            }
            // Also when the person used the app's own command for it.
            let covered = sowing ?? (goal == nil && old?.panes.count == new.panes.count ? old?.panes.first { was in
                was.index > 0 && was.id != nil && new.pane(was.key) == nil && new.panes.contains { $0.index == was.index && $0.isDraft }
            }.map { ($0.key, Date().timeIntervalSince1970 * 1000, 0, false) } : nil)
            if let one = covered, let index = old?.pane(one.key)?.index, index > 0, new.pane(one.key) == nil,
               let key = new.panes.first(where: { $0.index == index && $0.isDraft })?.key {
                sowing = nil
                sprouts[key] = Draft(after: one.key, since: one.since, isKept: true)
                board.cover(one.key, with: key)
                // Whatever was asked for meanwhile keeps it, but for a click on the tab it covers.
                if !one.isOff, var next = goal, next.shown.contains(one.key) {
                    let focus = next.focus
                    next.cover(one.key, with: key)
                    if focus != one.key { next.focus = focus }
                    goal = next
                }
            }
            for (key, was) in sprouts {
                guard let index = old?.pane(key)?.index, let id = new.panes.first(where: { $0.index == index })?.id, old?.pane(id) == nil,
                      !sent.contains(id), isBorn(id, since: was.since, in: sessions()) else { continue }
                reorder(order(tabs(), key, after: was.stands ?? was.after, draftBecame: id))
                board.rename(key, to: id)
                renamed(key, id)
                goal?.rename(key, to: id)
                sprouts[key] = nil
            }
            openers = openers.filter { new.pane($0.key) != nil }
            stuck = stuck.filter { new.pane($0) != nil }
            if let old, goal != nil || new.panes.count < old.panes.count {
                let wanted = goal?.shown ?? board.shown
                // The app counts its new sessions again when a half before them closes.
                func side(_ screen: Screen) -> [String] { screen.panes.filter { $0.index > 0 && $0.isDraft }.sorted { $0.index < $1.index }.map(\.key) }
                var had = side(old).filter(wanted.contains)
                let has = side(new)
                // The half that is gone was an empty one itself: the one with the cursor, as the app closes that.
                if goal == nil, had.count == has.count + 1, let gone = old.focused?.key, had.contains(gone) {
                    had.removeAll { $0 == gone }
                    sprouts[gone] = nil
                    board.rename(gone, to: "gone")
                }
                if had.count == has.count { for (a, b) in zip(had, has) where a != b { 
                    for path in [\Director.goal, \.unbent, \.before] { self[keyPath: path]?.rename(a, to: b) }
                    board.rename(a, to: b)
                    renamed(a, b)
                    if let one = sprouts.removeValue(forKey: a) { sprouts[b] = one }
                } }
            }
            sprouts = sprouts.filter { new.pane($0.key) != nil }
            if let id = new.focused?.id { lastHome = id }
            if goal == nil {
                offer(new)
                adopt(board)
            }
        }
        changed()
    }

    private func offer(_ now: Screen) {
        guard let back = lost, !now.isGuess else { return }
        if now.all.count > 1 {
            // They are all there.
            lost = nil
            restored()
            return adopt(back.board)
        }
        guard stage.isHere else { return }
        if back.at == nil { lost?.at = stage.time }
        if stage.time - (back.at ?? stage.time) > 90 { return lost = nil }
        let open = Set(sessions().filter { !$0.isArchived }.map(\.id))
        guard let key = now.keys.first, back.board.shown.contains(key), back.board.shown.allSatisfy({ open.contains($0) && tabs().contains($0) }), hasRoom(for: back.board) else { return }
        lost = nil
        stage.offerBack { [weak self] in
            guard let self, base?.shown.count == 1 else { return }
            restored()
            want("bring back", back.board.filled(tabs()))
        }
    }

    /// Lays groups over the columns on screen.
    private func adopt(_ groups: Board) {
        guard let screen, screen.isCode else { return }
        let next = groups.matched(to: screen.all.map { $0.map(\.key) }, main: screen.mainColumn, focus: screen.focused?.key)
        if next != board { board = next; save() }
    }

    /// Another run of the Claude app: nothing known about the old one holds.
    func reset() {
        wish += 1
        if board.groups.count > 1 { lost = (board, nil) }
        (screen, goal, draft, asked, openers, lastHome, sprouts, seed, sowing) = (nil, nil, nil, nil, [:], nil, [:], nil, nil)
        (deaf, fresh, isLoose, visitors, before, born, link, left) = ([:], [:], false, [], nil, nil, nil, nil)
        changed()
    }

    /// The app's log names the focus before the layout does.
    func hint(_ id: String?) {
        guard goal == nil else { return }
        asked = id.map { ($0, Date()) }
        left = id == nil ? Date() : nil
        changed()
    }

    func tick() {
        if let at = sowing?.at, stage.time - at > 60 { sowing = nil }
        if let at = asked?.at, Date().timeIntervalSince(at) > 8 { asked = nil; changed() }
        // Whatever hangs, the bar is free again.
        if goal != nil, stage.time - since > 60 { stage.note("too long"); stop() }
    }

    // MARK: What the person asks for

    private func want(_ name: String, _ next: Board, isLoose: Bool = false, seed: String? = nil) {
        stage.note("\(name): \(sketch(next))")
        wish += 1
        let isStale = asked.map { $0.key != screen?.focused?.key } ?? (left != nil && screen?.focused?.isDraft != true)
        left = nil
        (tries, pinned, whyPinned, since, asked, unbent, lost) = ([:], [], nil, stage.time, nil, nil, nil)
        // A new session that is still on its way comes all the same, unless its half was asked for something else.
        self.seed = seed ?? self.seed.flatMap { next.shown.contains($0) ? $0 : nil }
        // While a session is only here to close a half, what it covers is still what was on screen.
        before = isLoose || screen?.isCode != true ? nil : job == nil ? board : visitors.contains(link?.key ?? "") ? before : nil
        // Only the groups changed: the window is right already.
        if goal == nil, !isLoose, !isStale, self.seed == nil, let screen, screen.isCode, next.shown == screen.keys, next.focus == screen.focused?.key {
            board = next
            save()
            return changed()
        }
        self.isLoose = isLoose
        goal = next
        changed()
        guard job == nil else { return }
        job = Task { [weak self] in
            await self?.drive()
            self?.job = nil
            self?.changed()
        }
    }

    private func sketch(_ board: Board) -> String {
        board.groups.map { $0.shown.map { Session.isSafe($0) ? String($0.dropFirst(6).prefix(4)) : $0 }.joined(separator: "/") + "+\($0.tabs.count)" }.joined(separator: " | ")
    }

    /// Where a wish starts from; nil while the window is unknown or shows another part of the app.
    private var base: Board? {
        if let goal, !isLoose { return goal.filled(tabs()) }
        guard screen?.isCode == true, !board.groups.isEmpty else { return nil }
        return live.filled(tabs())
    }

    func open(_ key: String) {
        if key == Pane.mainDraft { return openMain() }
        // The tab that a new session was about to cover: the person changed their mind.
        if key == seed { seed = nil }
        if key == sowing?.key { sowing?.isOff = true }
        guard var next = base else { return want("open", Board().alone(key), isLoose: true) }
        next.show(key, in: next.group(of: key))
        want("open", next)
    }

    /// In the half where the person works, as in an editor.
    func openNew() {
        // A session under the main one, in its column, is not the main one.
        if let next = base, next.shown.count > 1, let key = next.focus,
           goal == nil ? screen?.pane(key).map({ $0.index != 0 }) ?? (next.group(of: key) != next.main) : next.group(of: key) != next.main {
            // Pressed twice.
            if key == seed || key == sowing?.key, goal != nil { return }
            // Empty already: only the cursor goes there. The tab that waits behind it stays.
            if Pane.isDraft(key) { return want("new", next) }
            guard stage.canPress else { return stage.askForMenu() }
            return want("new here", next, seed: key)
        }
        openMain()
    }

    /// The new session of the main half: the app keeps one, with its text.
    private func openMain() {
        if draft == nil { draft = Draft(after: groups.focus.flatMap { Session.isSafe($0) ? $0 : nil } ?? lastHome, since: Date().timeIntervalSince1970 * 1000, isKept: true) }
        draft?.isKept = true
        guard var next = base else { return want("new", Board().alone(Pane.mainDraft), isLoose: true) }
        next.show(Pane.mainDraft, in: next.main)
        want("new", next)
    }

    /// The window after a drop; nil when the drop changes nothing.
    func board(after drop: Drop, of key: String) -> Board? {
        guard let base else { return nil }
        let key = alive(key)
        let next = base.after(drop, of: key, order: tabs())
        return next == base ? nil : next
    }

    func hasRoom(for next: Board) -> Bool { next.groups.count <= max(stage.room, groups.groups.count) }

    /// A new session's tab can become a session while the person holds it.
    private func alive(_ key: String) -> String { key == Pane.mainDraft && draft == nil ? born ?? key : key }

    func drop(_ held: String, _ drop: Drop) {
        let key = alive(held)
        guard base != nil else { return open(key) }
        guard let next = board(after: drop, of: key) else { return }
        if !hasRoom(for: next) { return stage.say("Fereastra e prea îngustă pentru încă o jumătate") }
        if isStuck(next) { return stage.say("Nu se poate muta într-acolo") }
        if next.shown.contains(Pane.mainDraft) || key == Pane.mainDraft { draft?.isKept = true }
        want("drop \(drop)", next)
    }

    /// Halves that stand one above the other: the bar has no way to put the same ones in other columns.
    private func isStuck(_ next: Board) -> Bool {
        guard let base, base.groups.contains(where: { $0.shown.count > 1 }) else { return false }
        return Set(next.shown) == Set(base.shown) && next.groups.map(\.shown) != base.groups.map(\.shown)
    }

    /// Side by side with the tab next to it, or back to one view.
    func toggle() {
        guard let base else { return stage.say("Deschide întâi o sesiune") }
        guard base.shown.count == 1 else { return keepOnly(base.focus ?? base.shown[0]) }
        guard let next = neighbour(of: base.shown[0], in: tabs(), where: { Session.isSafe($0) && $0 != base.shown[0] }) else {
            return stage.say("Deschide încă o sesiune, apoi apasă aici")
        }
        drop(next, .beside(0, .right))
    }

    func keepOnly(_ key: String) {
        guard let base else { return }
        want("one view", base.alone(key))
    }

    /// The column with the cursor goes one place left or right.
    func move(_ side: Side) {
        guard let next = base?.moved(side) else { return stage.say("Nu se poate muta într-acolo") }
        if isStuck(next) { return stage.say("Nu se poate muta într-acolo") }
        want("move \(side)", next)
    }

    func close(_ key: String) {
        let all = tabs()
        guard var next = base else {
            if key == Pane.mainDraft { draft = nil }
            forget([key].filter(Session.isSafe))
            return changed()
        }
        let isShown = next.shown.contains(key)
        // The only tab, and an empty one: there is nothing to go to.
        if key == Pane.mainDraft, all == [key] { return }
        if isShown, next.groups[next.group(of: key)].shown.count == 1,
           let home = key == Pane.mainDraft ? draft?.after : sprouts[key]?.after, all.contains(home), next.members(next.group(of: key), in: all).contains(home), !next.shown.contains(home) {
            // Back to the tab it came from.
            next.show(home, in: next.group(of: key))
        } else {
            next.take(key, all)
        }
        // The app cannot show only a new session of a side half: its own empty one stands in.
        if !next.shown.contains(where: { Session.isSafe($0) || $0 == Pane.mainDraft }) {
            next.groups.insert(Group(shown: [Pane.mainDraft], isMain: true), at: 0)
            for g in next.groups.indices.dropFirst() { next.groups[g].isMain = false }
            next.focus = next.focus ?? Pane.mainDraft
        }
        if key == Pane.mainDraft { draft = nil }
        forget([key].filter(Session.isSafe))
        if next.shown.contains(Pane.mainDraft), draft == nil { draft = Draft(after: nil, since: Date().timeIntervalSince1970 * 1000, isKept: true) }
        if isShown || goal != nil { want("close", next) } else { board = next; save(); changed() }
    }

    /// The person moved a tab: the new sessions keep the place they have in `ids`, right after a session, or first.
    func seat(_ ids: [String]) {
        for (at, key) in ids.enumerated() where Pane.isDraft(key) {
            let left = ids[..<at].last(where: Session.isSafe) ?? ""
            if key == Pane.mainDraft { draft?.after = left } else { sprouts[key]?.stands = left }
        }
    }

    /// A click on the empty part above a half brings the cursor there.
    func pick(_ g: Int) {
        guard let base, base.groups.indices.contains(g), base.groups.count > 1, base.focus.map(base.group) != g, let key = base.groups[g].shown.first,
              Session.isSafe(key) || stage.canPress else { return }
        open(key)
    }

    func closeOthers(_ key: String) {
        let rest = tabs().filter { $0 != key }
        guard let base else { return open(key) }
        if key != Pane.mainDraft { draft = nil }
        want("close others", base.alone(key))
        forget(rest.filter(Session.isSafe))
    }

    // MARK: Towards the goal

    private func drive() async {
        var isFirst = true, silent = 0, isBlind = false, served = wish
        while let goal {
            if served != wish { (served, silent, isBlind) = (wish, 0, false) }
            let mine = wish
            // For a plain click, or one more half, the picture at hand is good enough: the link goes out at once.
            let known = isFirst && !isLoose && screen?.main?.isDraft != true ? screen.flatMap { isPlain($0, goal) || isOneMore($0, goal) ? $0 : nil } : nil
            isFirst = false
            let seen: Screen?
            if let known { seen = known } else { seen = await look() }
            guard mine == wish, let goal = self.goal else { continue }
            guard let now = seen else {
                silent += 1
                // Nobody can tell what is on screen, but a link works all the same.
                if goal.shown.count == 1, screen?.isSplit != true, !isBlind { isBlind = true; go(goal.shown[0]) }
                if silent >= 4 { before = nil; finish(isBlind ? nil : "Aplicația Claude nu a răspuns. Mai încearcă o dată") }
                await stage.pause(0.3)
                continue
            }
            silent = 0
            if isLoose || !now.isCode {
                let key = goal.focus ?? goal.shown[0]
                if now.isCode, now.pane(key) != nil { finish(nil); continue }
                guard attempt("open", 3) else { finish("Sesiunea nu s-a deschis"); continue }
                go(key)
                _ = await settle(6) { $0.isCode && $0.pane(key) != nil }
                continue
            }
            let target = goal.shown
            if now.keys == target || now.all.contains(where: { $0.count > 1 }) && Set(now.keys) == Set(target) {
                if let wished = unbent, stage.canPress, attempt("unbend", 1) {
                    unbent = nil
                    self.goal = wished
                    continue
                }
                // An earlier link to another tab may still be on its way: links are followed in order, so this one comes last.
                if let key = goal.focus, let link, link.key != key, stage.time - link.at < 1.5, key == Pane.mainDraft || Session.isSafe(key),
                   now.pane(key)?.index == 0 || now.expanded == nil, attempt("overtaken", 1) { go(key); continue }
                if let seed {
                    if now.focused?.key != seed, attempt("focus \(seed)", 3) { await focus(seed) } else { await sow(seed, now) }
                    continue
                }
                if let key = goal.focus, now.focused?.key != key, attempt("focus \(key)", 3) { await focus(key); continue }
                arrive()
                continue
            }
            if await stepBack(now, goal) { continue }
            guard attempt("steps", 24) else { finish("Nu am reușit să așez jumătățile. Mai încearcă o dată"); continue }
            guard let route = Route(from: now.keys, main: now.keys.firstIndex(of: now.main?.key ?? "") ?? 0, to: target, isFixed: isFixed) else {
                await bend(now)
                continue
            }
            if now.expanded != nil, !route.closes.isEmpty || !route.splits.isEmpty || route.go == Pane.mainDraft, await unfold(now) { continue }
            let hosts = hosts(in: now).filter { id in now.expanded == nil || now.pane(id)?.index == now.expanded }
            if !route.splits.isEmpty, target.contains(Pane.mainDraft), !hosts.isEmpty, hosts.allSatisfy(route.closes.contains), guest(in: now) == nil {
                let back = route.closes.filter(target.contains)
                if !back.isEmpty { pinned.formUnion(back); continue }
            }
            let isSplitFirst = route.splits.first.map { $0 != now.main?.key && (!hosts.isEmpty || route.go == nil) } ?? false
                && (route.go == nil || route.go == Pane.mainDraft || isDeaf(route.go!))
            if let key = hardest(route.closes) { await close(key, now) }
            else if isSplitFirst { await split(route.splits[0], now, hosts) }
            else if let key = route.go { await show(key) }
            else if let key = route.splits.first { await split(key, now, hosts) }
        }
    }

    /// The new session takes the place of `key`, whose half has the cursor.
    private func sow(_ key: String, _ now: Screen) async {
        seed = nil
        guard let pane = now.pane(key), now.focused?.key == key else { return finish("Sesiunea nouă nu s-a deschis") }
        if pane.index == 0 {
            // That half is the main one by now: there the app keeps the text of its new session.
            draft = draft ?? Draft(after: key, since: Date().timeIntervalSince1970 * 1000, isKept: true)
            draft?.isKept = true
            if var next = goal {
                let focus = next.focus
                next.show(Pane.mainDraft, in: next.group(of: key))
                if focus != key { next.focus = focus }
                goal = next
            }
            return changed()
        }
        let mine = wish
        sowing = (key, Date().timeIntervalSince1970 * 1000, stage.time, false)
        let isThere = await stage.press(.newHere)
        if !isThere { sowing = nil }
        // The person asked for something else while the app was looking for its command.
        guard mine == wish else { return }
        guard isThere else { return finish("Nu găsesc comanda File → New Session") }
        // `apply` gives it its place, now or later.
        _ = await settle(2) { $0.pane(key) == nil }
        guard mine == wish else { return }
        guard sowing == nil else { return finish("Sesiunea nouă nu s-a deschis. Poate Claude te întreabă ceva") }
        before = nil
        changed()
    }

    /// From an empty new session back to the tab it came from: the app has a command for that, and no half closes for it.
    private func stepBack(_ now: Screen, _ goal: Board) async -> Bool {
        guard stage.canPress, let (key, sprout) = sprouts.first(where: { !goal.shown.contains($0.key) }), let home = sprout.after,
              let at = now.keys.firstIndex(of: key), goal.shown.indices.contains(at), goal.shown[at] == home, now.pane(home) == nil,
              goal.shown.count == now.keys.count, attempt("back \(key)", 1) else { return false }
        let mine = wish
        await focus(key)
        guard mine == wish, screen?.focused?.key == key, await stage.press(.back), mine == wish else { return mine != wish }
        _ = await settle(1.5) { $0.pane(home) != nil }
        return true
    }

    /// First the half that may refuse: then nothing else is gone yet. A session that opened another one of them goes after it.
    private func hardest(_ keys: [String]) -> String? {
        let free = keys.filter { key in !keys.contains { openers[$0] == key } }
        let all = free.isEmpty ? keys : free
        return all.last { openers[$0] == nil } ?? all.last { openers[$0].flatMap { screen?.pane($0) } == nil } ?? all.last
    }

    private func isPlain(_ now: Screen, _ goal: Board) -> Bool {
        guard now.isCode, let route = route(now, goal) else { return false }
        return route.closes.isEmpty && route.splits.isEmpty && route.go != nil
    }

    /// Nothing goes away for it, and the window was looked at just now: the bar looks often while a tab is dragged.
    private func isOneMore(_ now: Screen, _ goal: Board) -> Bool {
        guard now.isCode, now.expanded == nil, !now.isGuess, Date().timeIntervalSince(now.askedAt) < 1.5, let route = route(now, goal) else { return false }
        return route.closes.isEmpty && route.go == nil && !route.splits.isEmpty
    }

    private func route(_ now: Screen, _ goal: Board) -> Route? {
        guard let main = now.main, let at = now.keys.firstIndex(of: main.key) else { return nil }
        return Route(from: now.keys, main: at, to: goal.shown, isFixed: isFixed)
    }

    /// How many things the app has to do until the window is as wished, and whether halves go away on the way and others
    /// come: then also those that keep their place become wider and narrower again.
    var way: (steps: Int, isRough: Bool) {
        guard let goal, let screen, screen.isCode, screen.keys != goal.shown else { return (0, false) }
        guard screen.expanded == nil, let route = route(screen, goal) else { return (9, true) }
        return (route.closes.count + route.splits.count + (route.go == nil ? 0 : 1), !route.closes.isEmpty && !route.splits.isEmpty)
    }
    /// On the way to another order, by a way around.
    var isBent: Bool { unbent != nil }

    /// Empty new sessions of the side halves, artifacts and projects: the bar has no way to open those.
    private func isFixed(_ key: String) -> Bool { key != Pane.mainDraft && !Session.isSafe(key) || pinned.contains(key) || !stage.canPress && isStuck(key) }

    /// Nobody is there who could close it.
    private func isStuck(_ key: String) -> Bool {
        guard !stuck.contains(key) else { return true }
        guard let opener = openers[key], let screen, screen.pane(key) != nil, screen.pane(opener) == nil else { return false }
        return isDeaf(opener) || !sessions().contains { $0.id == opener && !$0.isArchived }
    }

    private func attempt(_ what: String, _ most: Int) -> Bool {
        tries[what, default: 0] += 1
        return tries[what]! <= most
    }

    /// The window is as it should be.
    private func arrive() {
        guard let done = goal else { return }
        goal = nil
        adopt(done)
        sendOff()
        changed()
    }

    /// It cannot be: the bar goes back to what is really on screen, and says why.
    /// The app's words for the journal: no title of a session stays in them.
    private func plain(_ why: String) -> String {
        sessions().filter { $0.title.count > 2 }.sorted { $0.title.count > $1.title.count }.reduce(why) { $0.replacingOccurrences(of: $1.title, with: String($1.id.prefix(14))) }
    }

    private func finish(_ why: String?) {
        if let why { stage.say(why) }
        // Also the one whose × was pressed: its tab is gone from the list already, but the session is still there.
        if let back = before, let screen, screen.isCode, !Set(back.shown).isSubset(of: screen.keys), back.shown.allSatisfy({ key in tabs().contains(key) || screen.pane(key) != nil || sessions().contains { $0.id == key && !$0.isArchived } }) {
            // Half of the way is worse than none: what was on screen comes back, once.
            stage.note("back to \(sketch(back))")
            wish += 1
            (goal, before, isLoose, tries, pinned, whyPinned, unbent, since, seed) = (back, nil, false, [:], [], nil, nil, stage.time, nil)
            return changed()
        }
        before = nil
        (goal, isLoose, seed) = (nil, false, nil)
        wish += 1
        adopt(board)
        sendOff()
        changed()
    }

    /// Sessions with no tab that came only to close a half: the app now counts them as opened, the bar does not.
    private func sendOff() {
        let gone = visitors.filter { screen?.pane($0) == nil }
        visitors = []
        if !gone.isEmpty { forget(Array(gone)) }
    }

    private func stop() { before = nil; finish(nil) }

    /// Looks until the window is as `test` wants it; nil when that takes too long or the person wants something else.
    private func settle(_ limit: Double, _ test: (Screen) -> Bool) async -> Screen? {
        let end = stage.time + limit, mine = wish
        while mine == wish {
            if let now = await look(), mine == wish, test(now) { return now }
            if stage.time >= end { return nil }
            await stage.pause(0.05)
        }
        return nil
    }

    private func go(_ key: String) {
        link = (key, stage.time)
        if key == Pane.mainDraft { return stage.goNew() }
        sent.insert(key)
        fresh[key] = stage.time
        stage.go(to: key)
    }

    /// The sessions on screen that can be asked, the main one first.
    private func hosts(in now: Screen) -> [String] {
        now.panes.sorted { $0.index < $1.index }.compactMap(\.id).filter { !isDeaf($0) }
    }

    /// One half fills the window. Its session is asked for one that is open already: the app then shows them all again.
    /// Another part of the way, when that half cannot ask, is to put one there that can. False when there is no way.
    private func unfold(_ now: Screen) async -> Bool {
        guard let at = now.expanded, now.isSplit, attempt("unfold", 4) else { return false }
        if let host = now.panes.first(where: { $0.index == at })?.id, !isDeaf(host), let other = now.panes.compactMap(\.id).first(where: { $0 != host }) {
            let mine = wish
            let answer = await stage.split(other, from: host, isFresh: isFresh(host)) { [weak self] in self?.wish == mine }
            if case .noHelper = answer, mine == wish { deaf[host] = stage.time }
            _ = await settle(1) { $0.expanded == nil }
        } else if at != 0, let main = now.main?.id, !isDeaf(main) {
            go(main)
            _ = await settle(1) { $0.expanded != at }
        } else if now.main?.isDraft == true, let guest = guest(in: now) {
            draft?.isKept = true
            go(guest)
            _ = await settle(6) { $0.main?.id == guest }
        } else {
            return false
        }
        return true
    }

    private func isFresh(_ id: String) -> Bool { fresh[id].map { stage.time - $0 < 30 } ?? false }
    private func isDeaf(_ id: String) -> Bool { deaf[id].map { stage.time - $0 < 20 } ?? false }

    /// The main half shows another tab.
    private func show(_ key: String) async {
        guard attempt("show \(key)", 3) else { return finish("Sesiunea nu s-a deschis") }
        if screen?.main?.isDraft == true, goal?.shown.contains(Pane.mainDraft) == true { draft?.isKept = true }
        if key == Pane.mainDraft, let now = screen, now.focused?.index != 0, let main = now.main?.id {
            // The app leaves the cursor where it is, and the person would write to the wrong session.
            let mine = wish
            go(main)
            _ = await settle(0.8) { $0.focused?.index == 0 }
            guard mine == wish else { return }
        }
        go(key)
        _ = await settle(6) { $0.isCode && $0.main?.key == key }
    }

    private func focus(_ key: String) async {
        guard let now = screen, let pane = now.pane(key), now.focused?.key != key else { return }
        if pane.id != nil {
            // A link to a half that is hidden would change its place with the main one.
            if now.expanded != nil, pane.index != 0, now.expanded != pane.index, await unfold(now) { return }
            go(key)
            _ = await settle(1) { $0.focused?.key == key }
            return
        }
        if !stage.canPress, key == Pane.mainDraft, let guest = guest(in: now) {
            // Another session takes its place for a moment, with the cursor; then it comes back.
            draft?.isKept = true
            go(guest)
            if await settle(3, { $0.main?.id == guest && $0.focused?.index == 0 }) != nil { go(key); _ = await settle(3) { $0.main?.isDraft == true } }
            return
        }
        guard stage.canPress else { return stage.askForMenu() }
        let mine = wish
        for _ in now.panes {
            let was = screen?.focused?.key
            guard await stage.press(.focusNext), mine == wish else { return }
            if let new = await settle(0.6, { $0.focused?.key != was }), new.focused?.key == key { return }
            guard mine == wish else { return }
        }
    }

    private func split(_ key: String, _ now: Screen, _ hosts: [String]) async {
        let mine = wish
        guard attempt("split \(key)", 4) else { return finish("A doua jumătate nu s-a deschis. Mai trage o dată tab-ul") }
        var isEarly = false
        for host in hosts where host != key {
            let answer = await stage.split(key, from: host, isFresh: isFresh(host)) { [weak self] in self?.wish == mine }
            switch answer {
            case .done:
                openers[key] = host
                stuck.remove(key)
                deaf[host] = nil
                if await settle(3, { $0.pane(key) != nil }) != nil { save() }
                return
            case .noHelper:
                guard mine == wish else { return }
                stage.note("split: \(host.prefix(14)) does not answer")
                deaf[host] = stage.time
            case .refused(let why):
                guard mine == wish else { return }
                stage.note("split refused: \(plain(why).prefix(300))")
                if ["on screen right now", "too late", "no answer", "answer in time", "layout commands right now"].contains(where: why.contains) { return await stage.pause(0.3) }
                if why.contains("can arrange only itself") { deaf[host] = stage.time; continue }
                // That session has only just started, and does not know the app yet.
                if why.contains(Director.early), stage.time - since < 15 { isEarly = true; continue }
                // A session started from the phone may not show others here: the app wants the person's own hand for that.
                // The bar keeps to it, and asks nobody else.
                return finish(why.contains("user's own approval") ? "Claude nu lasă bara aici. Trage sesiunea din lista din stânga"
                    : why.contains("split view is full") ? "Fereastra e prea îngustă pentru încă o jumătate"
                    : why.contains("dialog or menu") ? "Închide întâi fereastra sau meniul deschis în Claude"
                    : why.contains("archived") ? "Sesiunea e arhivată" : "Aplicația Claude nu a permis")
            }
        }
        if isEarly { return await again("split \(key)") }
        await findHost(for: key, now)
    }

    static let early = "no connected MCP tool"
    /// Nothing was tried: it does not count.
    private func again(_ what: String) async {
        tries[what, default: 1] -= 1
        tries["steps", default: 1] -= 1
        await stage.pause(0.3)
    }

    /// Nobody on screen can add a half: an empty new session never can, and a session may be asleep.
    private func findHost(for key: String, _ now: Screen) async {
        guard let goal else { return }
        let mine = wish
        if let guest = guest(in: now), attempt("guest", 2) {
            // A third session comes for a moment, adds the half, and gives its place back.
            draft?.isKept = true
            go(guest)
            _ = await settle(8) { $0.main?.id == guest }
            return
        }
        if goal.shown.contains(Pane.mainDraft) {
            guard stage.canPress else { stage.askForMenu(); return finish(nil) }
            // Only two tabs: the session comes to the main half, with an empty new session beside it.
            draft?.isKept = true
            go(key)
            guard await settle(6, { $0.main?.id == key }) != nil, await stage.press(.newRight), await settle(3, { $0.isSplit }) != nil else {
                guard mine == wish else { return }
                return finish("Nu am putut deschide sesiunea nouă alături")
            }
            guard mine == wish else { return }
            before = nil
            return finish(nil)
        }
        // The one that is opened now wakes up, and takes the other one in: the sides are changed, but both are there.
        guard attempt("swap", 1), let g = goal.groups.firstIndex(where: { $0.shown.contains(key) }) else { return finish("A doua jumătate nu s-a deschis. Mai trage o dată tab-ul") }
        self.goal!.groups.insert(self.goal!.groups.remove(at: g), at: 0)
    }

    /// A session that is not on screen and need not be: the one that was there last.
    private func guest(in now: Screen) -> String? {
        tabs().filter { Session.isSafe($0) && goal?.shown.contains($0) != true && now.pane($0) == nil && !isDeaf($0) }.max { focusedAt($0) < focusedAt($1) }
    }

    private func close(_ key: String, _ now: Screen) async {
        let mine = wish
        guard attempt("close \(key)", 3), let pane = now.pane(key) else { return keep(key) }
        if let id = pane.id {
            let hosts = hosts(in: now).filter { $0 != id }
            for host in hosts.filter({ $0 == openers[id] }) + hosts.filter({ $0 != openers[id] }) {
                // The menu closes any half: nobody has to be found first.
                if stage.canPress, openers[id] == nil { break }
                // The others are asked only while nobody knows who opened it.
                if let known = openers[id], known != host { break }
                // The app does not close the half that holds the cursor: there the first of the two would be in vain.
                for step in (stage.canPress && openers[id] == host && now.focused?.key == key ? 1 : 0)..<2 {
                    // First asked with the cursor where the person has it: who did not open that half is refused in any case.
                    if step > 0 { go(host); _ = await settle(0.8) { $0.focused?.id == host } }
                    guard mine == wish else { return }
                    let answer = await stage.closeOpened(id, by: host, isFresh: isFresh(host)) { [weak self] in self?.wish == mine }
                    guard mine == wish else { return }
                    if case .done = answer {
                        if await settle(1.5, { $0.pane(key) == nil }) != nil || mine != wish { return }
                        break
                    }
                    guard case .refused(let why) = answer else { deaf[host] = stage.time; break }
                    stage.note("close refused: \(plain(why).prefix(120))")
                    if why.contains(Director.early), stage.time - since < 15 { if stage.canPress { break } else { return await again("close \(key)") } }
                    if why.contains("unsaved work") { return keep(key, "Sesiunea are ceva nesalvat. Salvează întâi, apoi mai încearcă") }
                    if ["too late", "answer in time", "no answer", "on screen right now", "layout commands right now"].contains(where: why.contains) {
                        // The last try: the menu can do it too.
                        if stage.canPress, tries["close \(key)", default: 0] >= 3 { return await closeByMenu(key, pane) }
                        return await stage.pause(0.3)
                    }
                    if why.contains("dialog or menu") { return finish("Închide întâi fereastra sau meniul deschis în Claude") }
                    // What the bar remembers is wrong: next time this half is tried first, before anything else is gone.
                    if why.contains("wasn't opened by"), openers[id] == host { openers[id] = nil; save() }
                    if !why.contains("cursor is in that pane") { break }
                }
            }
        }
        if stage.canPress { return await closeByMenu(key, pane) }
        if let id = pane.id, let opener = openers[id], now.pane(opener) == nil, !isDeaf(opener), sessions().contains(where: { $0.id == opener && !$0.isArchived }) {
            // Only the session that opened it can close it: that one comes on screen for a moment.
            if now.main?.isDraft == true, goal?.shown.contains(Pane.mainDraft) == true { draft?.isKept = true }
            if !tabs().contains(opener) { visitors.insert(opener) }
            // What it covers comes back if this does not help.
            before = before ?? board.matched(to: now.all.map { $0.map(\.key) }, main: now.mainColumn, focus: now.focused?.key)
            go(opener)
            if await settle(6, { $0.main?.id == opener }) != nil || mine != wish { return }
            deaf[opener] = stage.time
        }
        if pane.id != nil { stuck.insert(key) }
        keep(key)
    }

    private func closeByMenu(_ key: String, _ pane: Pane) async {
        let mine = wish
        await focus(key)
        guard mine == wish else { return }
        guard let now = screen, now.focused?.key == key, now.isSplit else { return }
        let isThere = await stage.press(.close)
        guard mine == wish else { return }
        guard isThere else { return finish("Nu găsesc comanda din meniul View → Split View") }
        if await settle(1.5, { $0.panes.count < now.panes.count || pane.id != nil && $0.pane(key) == nil }) != nil || mine != wish { return }
        // The app asks before it throws away what the person wrote. One press is enough: it is their answer now.
        finish("Răspunde la întrebarea din fereastră")
    }

    /// A half that cannot be closed: it stays where it is if it may, else the wish cannot be.
    private func keep(_ key: String, _ why: String? = nil) {
        guard goal?.shown.contains(key) == true, !pinned.contains(key) else {
            if why == nil, !stage.canPress { stage.askForMenu() }
            return finish(why ?? (stage.canPress ? "Claude nu a închis jumătatea. Mai încearcă o dată" : nil))
        }
        stage.note("stays: \(key.prefix(14))")
        pinned.insert(key)
        whyPinned = why ?? whyPinned
        tries["close \(key)"] = nil
    }

    /// No way leads to this order. The same halves in another order are better than nothing.
    private func bend(_ now: Screen) async {
        guard var next = goal else { return }
        let mine = wish
        if stage.canPress, Set(now.keys) == Set(next.shown), attempt("move", 5), await push(now, next.shown) { return }
        guard mine == wish else { return }
        let at = now.keys.firstIndex(of: now.main?.key ?? "") ?? 0
        func fits(_ board: Board) -> Bool { Route(from: now.keys, main: at, to: board.shown, isFixed: isFixed) != nil }
        guard attempt("bend", 3) else { return finish("Nu se poate muta într-acolo") }
        // Only the main half goes: the app does that itself, and a session beside it becomes the main one.
        if pinned.isEmpty, let main = now.main, main.id != nil, now.keys.filter({ $0 != main.key }) == next.shown, next.shown.contains(where: Session.isSafe), attempt("close main", 1) {
            guard stage.canPress else { stage.askForMenu(); return finish(nil) }
            return await closeByMenu(main.key, main)
        }
        // The new session only stands in the main half, which comes first.
        if let g = next.groups.firstIndex(where: { $0.shown.contains(Pane.mainDraft) }) {
            next.groups.insert(next.groups.remove(at: g), at: 0)
            if fits(next) { return bent(next, now) }
        }
        // What is there stays in its place, what is new comes after it.
        func rank(_ group: Group) -> Int { group.shown.compactMap { now.keys.firstIndex(of: $0) }.min() ?? now.keys.count }
        next.groups = next.groups.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        if fits(next) { return bent(next, now) }
        if let whyPinned { return finish(whyPinned) }
        if !stage.canPress, !pinned.isEmpty || now.keys.contains(where: isStuck) { stage.askForMenu(); return finish(nil) }
        finish(next.shown.contains { Pane.isDraft($0) && $0 != Pane.mainDraft } ? "Sesiunea nouă din dreapta poate rămâne singură abia după primul mesaj" : "Nu se poate muta într-acolo")
    }

    private func bent(_ next: Board, _ now: Screen) {
        // The same as on screen: nothing would move, and only the menu could.
        if next.shown == now.keys, unbent == nil, !stage.canPress || whyPinned != nil {
            if whyPinned == nil { stage.askForMenu() }
            return finish(whyPinned)
        }
        stage.note("bent: \(sketch(next))")
        if unbent == nil { unbent = goal }
        goal = next
        changed()
    }

    /// One place nearer to the order that is wanted, by the app's own menu.
    private func push(_ now: Screen, _ target: [String]) async -> Bool {
        guard let i = target.indices.first(where: { target[$0] != now.keys[$0] }) else { return false }
        await focus(target[i])
        guard screen?.focused?.key == target[i], await stage.press(.moveLeft) else { return false }
        return await settle(1, { $0.keys != now.keys }) != nil
    }

    private func focusedAt(_ id: String) -> Double { sessions().first { $0.id == id }?.focusedAt ?? 0 }
}
