import AppKit

/// `Bara Sesiuni --test`: the rules of the bar, checked with no window on screen.
@_optimize(none) @MainActor func runTests() async -> Never {
    var failed = 0, passed = 0
    let usual = Edges.usualSidebar
    // The numbers below count from this one.
    Edges.usualSidebar = 252
    setvbuf(stdout, nil, _IOLBF, 0)
    func check(_ name: String, _ isTrue: Bool, _ got: @autoclosure () -> Any = "") {
        isTrue ? (passed += 1) : (failed += 1)
        print(isTrue ? "ok   \(name)" : "FAIL \(name)  \(got())")
    }
    if let only = ProcessInfo.processInfo.environment["ONLY"] {
        await keyTests { check($0, $1, $2) }
        if only == "files" { await fileTests { check($0, $1, $2) } }
        if only == "motion" { await motionTests { check($0, $1, $2) } }
        print("\(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
    func json(_ more: [String: Any]) -> Session { Session(json: ["sessionId": "local_x", "createdAt": 200.0].merging(more) { $1 })! }

    // MARK: which sessions are tabs
    let a = Session(id: "local_a", title: "Prima", createdAt: 1, focusedAt: 500)
    let b = Session(id: "local_b", title: "A doua", createdAt: 2, focusedAt: 900)
    let c = Session(id: "local_c", title: "A treia", createdAt: 3, focusedAt: 300, turnAt: 9000)
    let old = Session(id: "local_old", title: "Veche", createdAt: 0, focusedAt: 50)
    let gone = Session(id: "local_gone", title: "Arhivată", createdAt: 0, focusedAt: 999, isArchived: true)
    let all = [c, gone, b, old, a]
    func ids(_ memory: Memory = Memory(since: 100), _ screen: Screen? = nil, _ draft: Draft? = nil, _ list: [Session]? = nil) -> [String] {
        strip(list ?? all, memory: memory, screen: screen, draft: draft).tabs.map { String($0.id.hasPrefix("local_") ? $0.id.dropFirst(6) : $0.id[...]) }
    }
    let first = strip(all, memory: Memory(since: 100), screen: nil, draft: nil)
    check("recent sessions are tabs, old and archived ones are not", ids() == ["a", "b", "c"])
    check("with no word from the window, the session opened last is current", first.current == "local_b")
    check("news in another session gives a blue dot", first.tabs[2].state == .unread)
    check("news seen on screen gives none", strip(all, memory: Memory(since: 100, seen: ["local_c": 8000]), screen: nil, draft: nil).tabs[2].state == .idle)
    check("no blue dot on a half that is on screen", strip(all, memory: Memory(since: 100), screen: Screen(panes: [Pane(id: "local_a", isFocused: true), Pane(index: 1, col: 1, id: "local_c")]), draft: nil).tabs[2].state == .idle)
    check("the order of the person wins", ids(Memory(since: 100, order: ["local_c", "local_a", "local_b"])) == ["c", "a", "b"])
    check("a name twice in the order does no harm", ids(Memory(since: 100, order: ["local_c", "local_a", "local_c"])) == ["c", "a", "b"])
    check("a closed tab goes", ids(Memory(since: 100, closed: ["local_a": 600])) == ["b", "c"])
    check("a closed session opened again comes back", ids(Memory(since: 100, closed: ["local_a": 400])).count == 3)
    check("only the app's own ids make a link", !Session.isSafe("local_a/../x") && !Session.isSafe("x") && Session.isSafe("local_1-b"))
    check("a session started from the phone is a tab", json(["remoteControlSpawn": ["createdByProgram": false]]).openedAt == 200)
    check("one that a program started is not, until it is opened", json(["remoteControlSpawn": ["createdByProgram": true]]).openedAt == 0 && json(["scheduledTaskId": "x"]).openedAt == 0 && json(["scheduledTaskId": "x", "lastFocusedAt": 300.0]).openedAt == 300)
    check("a session another one started is not, until it is opened", json(["spawnedFrom": ["sessionId": "y"]]).openedAt == 0)
    check("a side question never is", ids(Memory(since: 100), nil, nil, [json(["spawnedFrom": ["btw": true], "lastFocusedAt": 300.0])]).isEmpty)
    check("a turn left open by an earlier run of the app does not spin", strip([Session(id: "local_a", title: "", createdAt: 1, focusedAt: 500, workingSince: 700)], memory: Memory(since: 100), screen: nil, draft: nil, launchedAt: 800).tabs[0].state == .idle)

    // MARK: a new session
    let page = Screen(panes: [Pane(kind: "page", isFocused: true)])
    let draft = Draft(after: "local_a", since: 1000, isKept: true)
    check("an empty new session has a tab, right after the one it came from", ids(Memory(since: 100), page, draft) == ["a", Pane.mainDraft, "b", "c"])
    check("and it is the current one, not the old session", strip(all, memory: Memory(since: 100), screen: page, draft: draft).current == Pane.mainDraft)
    check("it shows at once, before the window answers", strip(all, memory: Memory(since: 100), screen: nil, draft: draft, asked: Pane.mainDraft).current == Pane.mainDraft)
    let newborn = Screen(panes: [Pane(id: "local_n", isFocused: true)])
    check("a session with no file yet has a tab", strip(all, memory: Memory(since: 100), screen: newborn, draft: nil).tabs.last == Tab(id: "local_n", title: Session.newTitle, state: .working))
    check("the first message leaves the tab in its place", ids(Memory(since: 100, order: order(["local_a", Pane.mainDraft, "local_b", "local_c"], draftBecame: "local_n")), newborn) == ["a", "n", "b", "c"])
    check("its place holds when its file comes", ids(Memory(since: 100, order: ["local_a", "local_n", "local_b", "local_c"]), newborn, nil, all + [Session(id: "local_n", title: "Nouă", createdAt: 5000, focusedAt: 0)]) == ["a", "n", "b", "c"])
    check("an older session opened over it is not the new one", !isBorn("local_b", since: 5000, in: all) && isBorn("local_n", since: 5000, in: all))
    var chat = Screen(panes: [Pane(kind: "chat", isFocused: true)]); chat.isCode = false
    check("in another part of the app no session is current", strip(all, memory: Memory(since: 100), screen: chat, draft: nil).current == nil && ids(Memory(since: 100), chat) == ["a", "b", "c"])

    // MARK: the strip
    let names = first.tabs.map(\.id)
    let place = Layout(groups: [first.tabs], size: CGSize(width: 1000, height: 36)) { _ in 60 }
    check("a click finds its tab", place.hit(CGPoint(x: 20, y: 10)) == .tab("local_a"))
    check("the end of a tab closes it", place.hit(CGPoint(x: place.tabs[0].frame.maxX - 10, y: 10)) == .close("local_a"))
    check("the four buttons answer", place.actions.map { place.hit(CGPoint(x: $0.frame.midX, y: 18)) } == [.action(.beside), .action(.new), .action(.left), .action(.right)])
    check("empty room is nothing", place.hit(CGPoint(x: 700, y: 10)) == nil)
    check("a drag to the end moves the tab", place.order(names, dropping: "local_a", at: 600, in: 0) == ["local_b", "local_c", "local_a"])
    check("a drag to the front moves the tab", place.order(names, dropping: "local_c", at: 3, in: 0) == ["local_c", "local_a", "local_b"])
    check("arrows move one place and stop at the end", nudge(["1", "2", "3"], "2", by: 1) == ["1", "3", "2"] && nudge(["1", "2"], "2", by: 1) == ["1", "2"])
    let many = (0..<30).map { Tab(id: "local_\($0)", title: "x", state: .idle) }
    let wide = CGSize(width: 900, height: 36)
    let end = Layout(groups: [many], size: wide) { _ in 200 }.scroll(toShow: "local_29", from: 0)!
    let moved = Layout(groups: [many], size: wide, scroll: [end.by]) { _ in 200 }
    check("too many tabs scroll to the current one", abs(moved.tabs[29].frame.maxX - moved.rooms[0].maxX) < 1)
    let both = Layout(groups: [many, many.map { Tab(id: $0.id + "b", title: "x", state: .idle) }], starts: [0, 400], size: wide, scroll: [0, 50]) { _ in 200 }
    check("each half scrolls by itself", both.tabs[0].frame.minX == 0 && both.tabs[30].frame.minX == 350 && both.furthest.allSatisfy { $0 > 0 })

    // MARK: the picture of the window
    let answer = #"{"main_window":{"tab":"code","sidebar_collapsed":false,"panes":[{"index":0,"col":0,"row":0,"kind":"session","session_id":"local_a","focused":false},{"index":1,"col":1,"row":0,"kind":"session","session_id":"local_b","focused":true}]}}"#
    let two = Screen(answer: answer)!
    check("the app's layout is read", two.all.map { $0.map(\.key) } == [["local_a"], ["local_b"]] && two.main?.key == "local_a" && two.isSplit)
    check("the half with the cursor is the current one", strip(all, memory: Memory(since: 100), screen: two, draft: nil).current == "local_b" && two.current == "local_b")
    let half = Screen(answer: #"{"main_window":{"tab":"code","panes":[{"index":0,"col":0,"row":0,"kind":"page","focused":true},{"index":1,"col":1,"row":0,"kind":"session","session_id":"local_b","focused":false}]}}"#)!
    check("a new session beside another has a half of its own", half.keys == [Pane.mainDraft, "local_b"])
    let full = Screen(answer: #"{"main_window":{"tab":"code","expanded_pane":1,"panes":[{"index":0,"col":0,"row":0,"kind":"session","session_id":"local_a","focused":false},{"index":1,"col":1,"row":0,"kind":"session","session_id":"local_b","focused":true}]}}"#)!
    check("a half that fills the window stands alone, but the split is known", full.columns.count == 1 && full.all.count == 2 && full.isSplit)
    check("another part of the app is known", Screen(answer: #"{"main_window":{"tab":"chat","panes":[{"index":0,"col":0,"row":0,"kind":"chat","focused":true}]}}"#)?.isCode == false)
    check("an answer that is no layout is none", Screen(answer: "Window layout tools are turned off here") == nil)
    let halvesOf = [[first.tabs[0], first.tabs[2]], [first.tabs[1]]]
    let split = Layout(groups: halvesOf, starts: [0, 500], size: CGSize(width: 1000, height: 36)) { _ in 60 }
    check("the right half's tab begins at the right half", split.tabs.first { $0.tab.id == "local_b" }?.frame.minX == 500 && split.hit(CGPoint(x: 510, y: 10)) == .tab("local_b"))
    check("the mouse knows its half", split.group(at: 499) == 0 && split.group(at: 501) == 1)
    func owned(_ active: Int) -> Layout { Layout(groups: halvesOf, starts: [0, 500], active: active, own: 136, past: 12, size: CGSize(width: 988, height: 43)) { _ in 60 } }
    check("the app's own buttons show at the end of the half where the person works, up to the end of the window", owned(0).gap == CGRect(x: 364, y: 0, width: 136, height: 43) && owned(1).gap == CGRect(x: 864, y: 0, width: 124, height: 43) && split.gap == nil)
    check("nothing of the bar stands there, or takes a click", [0, 1].allSatisfy { g in
        let one = owned(g), gap = one.gap!
        return one.actions.allSatisfy { !$0.frame.intersects(gap) } && !one.rooms[g].intersects(gap) && stride(from: gap.minX + 1, to: gap.maxX, by: 3).allSatisfy { one.hit(CGPoint(x: $0, y: 18)) == nil }
    })
    check("the app has its own square for one session alone", owned(0).actions.map(\.action) == [.new, .left, .right] && Layout(groups: [first.tabs], own: 136, past: 12, size: CGSize(width: 988, height: 43)) { _ in 60 }.actions.count == 4)
    let alone = Layout(groups: [first.tabs], own: 136, past: 12, size: CGSize(width: 988, height: 43)) { _ in 60 }, square = alone.actions.first { $0.action == .beside }!.frame
    check("the square pressed twice hits no other button", owned(1).hit(CGPoint(x: square.midX, y: 18)) == nil && Set(owned(1).actions.map(\.frame.minX)) == Set(alone.actions.filter { $0.action != .beside }.map(\.frame.minX)), (square, owned(1).actions))
    // Beside a closed sidebar the bar begins 127 points later than the first half.
    for (width, isOpen, hasNew) in [(558.0, true, true), (418.0, true, false), (382.0, false, true), (335.0, false, true), (320.0, false, true)] {
        let one = Layout(groups: [many, first.tabs], starts: [0, width - 127], active: 0, lead: 36, own: 136, past: 12, size: CGSize(width: 1300, height: 43)) { _ in 200 }
        let tab = one.tabs[0].frame, isWhole = tab.maxX <= one.rooms[0].maxX && one.canClose(one.tabs[0]) && one.hit(CGPoint(x: tab.maxX - 10, y: 18)) == .close(many[0].id)
        check("a first half of \(Int(width)) points: one tab is whole, with its ×", isWhole && (one.gap != nil) == isOpen && one.actions.contains { $0.action == .new } == hasNew, (one.rooms[0], one.gap as Any, one.actions.map(\.action)))
    }
    let crowded = Layout(groups: [many, first.tabs], starts: [0, 320], active: 0, lead: 36, own: 136, past: 12, size: CGSize(width: 988, height: 43)) { _ in 200 }
    check("in the narrowest half there is still room for a tab", crowded.rooms[0].width >= Layout.thinnest && crowded.actions.map(\.action) == [.new] && crowded.gap?.maxX == 320, crowded.rooms)

    // MARK: the groups
    let (A, B, C, N) = ("local_a", "local_b", "local_c", Pane.mainDraft), D4 = "local_d", E5 = "local_e"
    let every = [A, B, C, D4, E5]
    /// "ab|c*": columns with their tabs; the first of each is on screen, the star is the main one.
    func board(_ text: String, focus: String? = nil) -> Board {
        let list = text.split(separator: "|").map { part -> Group in
            let ids = part.filter { $0 != "*" }.map { $0 == "N" ? N : "local_\($0)" }
            return Group(tabs: ids.filter(Session.isSafe), shown: [ids[0]], isMain: part.contains("*"))
        }
        return Board(groups: list, focus: focus ?? list.first?.shown[0])
    }
    func text(_ board: Board?) -> String {
        guard let board else { return "nil" }
        return board.groups.map { g in (g.shown + every.filter { g.tabs.contains($0) && !g.shown.contains($0) }).map { $0 == N ? "N" : String($0.suffix(1)) }.joined() }.joined(separator: "|")
    }
    func dropped(_ start: String, _ key: String, _ drop: Drop) -> String { text(board(start).after(drop, of: key, order: every.filter { start.contains($0.suffix(1)) || $0 == key })) }
    let two2 = "ac*|bd"
    check("a tab dropped among another half's tabs goes there and shows", dropped(two2, C, .into(1)) == "a|cbd")
    check("so does the tab on screen: its half shows the next one", dropped(two2, B, .into(0)) == "bac|d" && dropped(two2, A, .into(1)) == "c|abd")
    check("the last tab of a half takes the half with it", dropped("ac*|b", B, .into(0)) == "bac" && dropped("a*|bd", A, .into(1)) == "abd")
    check("a drop on its own half only shows it", dropped(two2, C, .into(0)) == "ca|bd" && dropped(two2, A, .into(0)) == two2.replacingOccurrences(of: "*", with: ""))
    check("a drop between two halves makes a third", dropped(two2, C, .beside(0, .right)) == "a|c|bd" && dropped(two2, C, .beside(1, .left)) == "a|c|bd")
    check("a drop at the outer edges too", dropped(two2, C, .beside(0, .left)) == "c|a|bd" && dropped(two2, D4, .beside(1, .right)) == "ac|b|d")
    check("the tab on screen can become a half of its own", dropped("abc*", A, .beside(0, .right)) == "bc|a" && dropped("abc*", A, .beside(0, .left)) == "a|bc" && dropped(two2, B, .beside(0, .left)) == "b|ac|d")
    check("a whole half moves when it has one tab", dropped("ac*|b|d", D4, .beside(0, .right)) == "ac|d|b" && dropped("ac*|b", B, .beside(0, .left)) == "b|ac")
    check("where nothing changes, nothing is done", dropped("ac*|b", B, .beside(1, .left)) == "ac|b" && dropped("ac*|b", B, .beside(0, .right)) == "ac|b" && dropped("a*", A, .beside(0, .left)) == "a")
    check("the new session joins the main half only", dropped("a*|b", N, .into(1)) == "Na|b")
    let fromApp = board(two2)
    check("a tab of the right half, opened by the app in the main one, moves there", text(fromApp.matched(to: [[D4], [B]], main: 0, focus: D4)) == "dac|b")
    check("a half closed in the app gives its tabs to the main one", text(fromApp.matched(to: [[A]], main: 0, focus: A)) == "abcd")
    check("the main half closed in the app: the other takes all", text(fromApp.matched(to: [[B]], main: 0, focus: B)) == "bacd")
    check("a half opened in the app starts with its own tab", text(fromApp.matched(to: [[A], [B], [C]], main: 0, focus: C)) == "a|bd|c")
    check("halves moved in the app keep their tabs", text(fromApp.matched(to: [[B], [A]], main: 1, focus: B)) == "bd|ac")

    func way(_ now: [String], _ goal: [String], main: Int = 0, fixed: Set<String> = []) -> String {
        guard let one = Route(from: now, main: main, to: goal, isFixed: { fixed.contains($0) }) else { return "none" }
        func s(_ key: String) -> String { key == N ? "N" : String(key.suffix(1)) }
        return "x\(one.closes.map(s).joined()) >\(one.go.map(s) ?? "") +\(one.splits.map(s).joined())"
    }
    check("the way: another tab in the main half is one link", way([A, B], [C, B]) == "x >c +")
    check("the way: another tab in the right half", way([A, B], [A, C]) == "xb > +c")
    check("the way: a third half in the middle", way([A, B], [A, C, B]) == "xb > +cb")
    check("the way: a third half at the right end", way([A, B], [A, B, C]) == "x > +c")
    check("the way: the halves change places", way([A, B], [B, A]) == "xb >b +a")
    check("the way: only the right one stays", way([A, B], [B]) == "xb >b +")
    check("the way: a main half that stands on the right stays there", way([B, A], [B, A, C], main: 1) == "x > +c")
    check("a half that cannot be opened again is never closed", way([A, "draft:1"], [A, B, "draft:1"], fixed: ["draft:1"]) == "none" && way([A, "draft:1"], [B, "draft:1"], fixed: ["draft:1"]) == "x >b +")

    // MARK: where the mouse is
    let halves2 = [CGRect(x: 0, y: 0, width: 600, height: 500), CGRect(x: 600, y: 0, width: 600, height: 500)]
    func at(_ x: CGFloat) -> Drop? { dropZone(at: CGPoint(x: x, y: 200), of: halves2)?.drop }
    check("the line between two halves means a third one there", at(590) == .beside(0, .right) && at(610) == .beside(1, .left) && dropZone(at: CGPoint(x: 590, y: 9), of: halves2)!.frame == dropZone(at: CGPoint(x: 610, y: 9), of: halves2)!.frame)
    check("the middle of a half means that half", at(300) == .into(0) && at(900) == .into(1))
    check("the outer edges mean a new half there", at(20) == .beside(0, .left) && at(1190) == .beside(1, .right))
    check("with one view, a drop always splits", dropZone(at: CGPoint(x: 200, y: 9), of: [halves2[0]])?.drop == .beside(0, .left) && dropZone(at: CGPoint(x: 310, y: 9), of: [halves2[0]])?.drop == .beside(0, .right))

    // MARK: on the window
    let window = CGRect(x: 0, y: 100, width: 1600, height: 900), edges = Edges()
    let above = Seat.of(window: window, sidebar: 252, isSidebarHidden: false)
    check("the bar stands over the title row, in a small window as in a full one", above == CGRect(x: 252, y: 101, width: 1336, height: 43) && Seat.of(window: CGRect(x: 0, y: 33, width: 1728, height: 1084), sidebar: 252, isSidebarHidden: false) == CGRect(x: 252, y: 34, width: 1464, height: 43))
    check("at the very top of a screen there is no strip above the bar", Seat.of(window: CGRect(x: 0, y: 0, width: 1728, height: 1117), sidebar: 252, isSidebarHidden: false, isAtTop: true) == CGRect(x: 252, y: 0, width: 1464, height: 44))
    check("with the sidebar hidden it leaves the window's own buttons", Seat.of(window: CGRect(x: 0, y: 33, width: 1728, height: 1084), sidebar: 252, isSidebarHidden: true).minX == 180)
    let parts = halves(2, window: window, bar: above, edges: edges, isSidebarHidden: false)
    check("the halves share the chat and leave the sidebar", parts[0].minX == 252 && parts[0].maxX == parts[1].minX && parts[1].maxX == 1600 && parts[0].minY == 144)
    check("a closed sidebar leaves its strip of icons", halves(2, window: window, bar: above, edges: edges, isSidebarHidden: true).map(\.minX) == [53, 826.5])
    // A real case: 1728 points wide, sidebar closed, the second half as narrow as the app allows.
    let bigWindow = CGRect(x: 0, y: 69, width: 1728, height: 1048)
    var real4 = Edges(); real4.fit(4)
    let took = real4.line(at: CGPoint(x: 473, y: 500), window: bigWindow, columns: 4, isSidebarHidden: true)
    real4.drag(.cut(0), from: 473, to: 700, window: bigWindow, isSidebarHidden: true)
    func stands(_ edges: Edges, _ count: Int, _ window: CGRect, _ isHidden: Bool) -> [Int] { halves(count, window: window, bar: .zero, edges: edges, isSidebarHidden: isHidden).map { Int($0.minX.rounded()) } }
    check("four halves and a closed sidebar: the lines stand where they stood", took == .cut(0) && stands(real4, 4, bigWindow, true) == [53, 571, 891, 1309], stands(real4, 4, bigWindow, true))
    var told = Edges(); told.heed(Kept(weights: [1.2358208955223882, 0.7641791044776118, 1, 1], sidebar: 253), columns: 4)
    check("the same from the app's own file", stands(told, 4, bigWindow, true) == [53, 571, 891, 1309] && told.sidebar == 253, stands(told, 4, bigWindow, true))
    told.heed(Kept(weights: [], sidebar: nil), columns: 4)
    let wasEven = stands(told, 4, bigWindow, true)
    told.heed(Kept(weights: [3, 1], sidebar: 9000), columns: 4); told.heed(Kept(weights: [1, -1, 2, .nan], sidebar: .nan), columns: 4)
    check("no widths there, or those of another number of halves: equal, as in the app", wasEven == [53, 472, 891, 1309] && stands(told, 4, bigWindow, true) == wasEven && told.sidebar == 253)
    told.heed(Kept(weights: [2, 1, 1, 1], sidebar: 253), columns: 4); let kept4 = told
    told.heed(Kept(weights: nil, sidebar: 300), columns: 4)
    check("nothing known about the halves changes nothing there", told.cuts == kept4.cuts && told.sidebar == 300)
    var folded = Edges(); folded.sidebar = 253
    let closedIt = folded.drag(.sidebar, from: 255, to: 90, window: bigWindow, isSidebarHidden: false)
    let keeps = folded.sidebar
    let grew = folded.drag(.sidebar, from: 255, to: 305, window: bigWindow, isSidebarHidden: false)
    check("a sidebar pulled shut keeps its width for the next time", !closedIt && keeps == 253 && grew && folded.sidebar == 303)
    check("the strip of a closed sidebar can be pulled open", folded.line(at: CGPoint(x: 53, y: 500), window: bigWindow, columns: 2, isSidebarHidden: true) == .sidebar && folded.drag(.sidebar, from: 53, to: 333, window: bigWindow, isSidebarHidden: true) && folded.sidebar == 280)
    var pulled = edges
    check("a press on the line between the halves is known", edges.line(at: CGPoint(x: 928, y: 500), window: window, columns: 2, isSidebarHidden: false) == .cut(0) && edges.line(at: CGPoint(x: 928, y: 500), window: window, columns: 1, isSidebarHidden: false) == nil && edges.line(at: CGPoint(x: 253, y: 500), window: window, columns: 1, isSidebarHidden: false) == .sidebar)
    pulled.drag(.cut(0), to: 1100, window: window, isSidebarHidden: false)
    pulled.drag(.sidebar, to: 900, window: window, isSidebarHidden: false)
    check("the halves follow a line that was dragged, within the app's limits", abs(252 + pulled.inner(2)[0] * 1348 - 1100) < 1 && pulled.sidebar == 420)

    // MARK: the app's log
    let lines = "x [CCD] LocalSessions.setFocusedSession: sessionId=null\nx [CCD] LocalSessions.setFocusedSession: sessionId=local_a-1\nother\n"
    check("the log names the session with the focus", FocusLog.newest(in: Data(lines.utf8)) == .some("local_a-1"))
    check("the log says when there is none", FocusLog.newest(in: Data("LocalSessions.setFocusedSession: sessionId=null\n".utf8)) == .some(nil) && FocusLog.newest(in: Data("nothing\n".utf8)) == .none)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("bara-test-\(getpid()).log")
    func add(_ text: String) { let h = try! FileHandle(forWritingTo: file); try! h.seekToEnd(); try! h.write(contentsOf: Data(text.utf8)); try! h.close() }
    try! Data("LocalSessions.setFocusedSession: sessionId=local_old\n".utf8).write(to: file)
    let log = FocusLog(file: file)
    let before = log.look()
    add("LocalSessions.setFocusedSession: sess"); let part = log.look()
    add("ionId=local_b\n"); let whole = log.look()
    try! FileManager.default.removeItem(at: file); try! Data("LocalSessions.setFocusedSession: sessionId=null\n".utf8).write(to: file)
    let turned = log.look()
    check("the log is followed: nothing old, no half lines, and into a new file", before == nil && part == nil && whole?.id == "local_b" && turned != nil && turned?.id == nil)
    try? FileManager.default.removeItem(at: file)

    // MARK: the steps, on a pretend window
    @MainActor final class World {
        let claude: PretendClaude, director: Director
        var tabs: [String], files: [Session], closed: [String: Date] = [:]
        init(_ halves: [String?], cursor: Int = 0, tabs: [String]) {
            claude = PretendClaude(halves, cursor: cursor)
            for i in claude.halves.indices.dropFirst() where halves[i] != nil { claude.halves[i].by = halves[0] }
            director = Director(stage: claude)
            self.tabs = tabs
            files = tabs.enumerated().map { Session(id: $1, title: $1, createdAt: Double($0 + 1), focusedAt: Double(100 - $0)) }
            for i in claude.halves.indices.dropFirst() where halves[i] != nil { director.restore(nil, openers: Dictionary(uniqueKeysWithValues: claude.halves.dropFirst().compactMap { h in h.id.map { ($0, h.by ?? "") } })) }
            director.sessions = { [unowned self] in files }
            director.tabs = { [unowned self] in strip(files, memory: Memory(closed: closed.mapValues { _ in 1e15 }, order: self.tabs), screen: director.picture, draft: director.draft, sprouts: director.sprouts).tabs.map(\.id) }
            director.reorder = { [unowned self] in self.tabs = $0 }
            director.forget = { [unowned self] ids in ids.forEach { self.closed[$0] = Date() } }
            // As the bar does: closed, but on screen after that, is open again.
            director.changed = { [unowned self] in
                guard director.goal == nil, let screen = director.screen, screen.isCode else { return }
                for id in screen.panes.compactMap(\.id) where closed[id] ?? .distantFuture < screen.askedAt { closed[id] = nil }
            }
        }
        func done() async { while let job = director.job { await job.value; await Task.yield() } }
        func start() async -> World { await director.look(); return self }
        var short: String { claude.said.joined(separator: " / ") }
        /// The tabs above each half, the one on screen first.
        var groups: String {
            let board = director.groups, all = director.tabs()
            return board.groups.indices.map { g in
                let own = all.filter { board.group(of: $0) == g }
                return (board.groups[g].shown + own.filter { !board.groups[g].shown.contains($0) }).map { $0 == Pane.mainDraft ? "N" : String($0.suffix(1)) }.joined()
            }.joined(separator: "|")
        }
    }
    func world(_ halves: [String?], cursor: Int = 0, tabs: [String] = [A, B, C], _ set: (PretendClaude) -> Void = { _ in }) async -> World {
        let one = World(halves, cursor: cursor, tabs: tabs)
        set(one.claude)
        return await one.start()
    }
    /// What the person does, then the window and the groups as they must be.
    func scene(_ name: String, _ w: World, _ act: (Director) -> Void, _ picture: String, groups: String? = nil, tabs: [String]? = nil, closed: [String]? = nil, says: String? = nil) async {
        act(w.director)
        await w.done()
        await w.director.look()
        let isRight = w.claude.picture == picture && (groups == nil || w.groups == groups) && (tabs == nil || w.director.tabs() == tabs)
            && (closed == nil || Set(w.closed.keys) == Set(closed!)) && (says == nil ? w.claude.said.isEmpty : w.claude.said.count == 1 && w.short.contains(says!)) && w.director.goal == nil
        check(name, isRight, "window «\(w.claude.picture)» groups \(w.groups) tabs \(w.director.tabs()) closed \(w.closed.keys) said \(w.short) presses \(w.claude.presses) links \(w.claude.links)\n     \(w.claude.notes.suffix(14).joined(separator: "\n     "))")
    }
    /// With the person's permission for the menu and without it: the same must come out.
    func twice(_ name: String, _ halves: [String?], cursor: Int = 0, tabs: [String] = [A, B, C, D4], _ act: (Director) -> Void, _ picture: String, groups: String? = nil, closed: [String]? = nil) async {
        for can in [false, true] {
            await scene(name + (can ? "" : ", with no permission"), await world(halves, cursor: cursor, tabs: tabs) { $0.canPress = can }, act, picture, groups: groups, closed: closed)
        }
    }

    // Drops
    await twice("drag to the right", [A], { $0.drop(B, .beside(0, .right)) }, "a b!", groups: "acd|b")
    await twice("drag to the left", [A], { $0.drop(B, .beside(0, .left)) }, "b! a", groups: "b|acd")
    await twice("drag the tab on screen to the right: the next one shows on the left", [A], { $0.drop(A, .beside(0, .right)) }, "b a!", groups: "bcd|a")
    await twice("drop between two halves: a third one, in the middle", [A, B], { $0.drop(C, .beside(0, .right)) }, "a c! b", groups: "ad|c|b")
    await twice("the same from the other side of the line, with the cursor on the right", [A, B], cursor: 1, { $0.drop(C, .beside(1, .left)) }, "a c! b", groups: "ad|c|b")
    await twice("drop at the far right: a third one there", [A, B], { $0.drop(C, .beside(1, .right)) }, "a b c!", groups: "ad|b|c")
    await twice("drop at the far left: a third one there", [A, B], { $0.drop(C, .beside(0, .left)) }, "c! a b", groups: "c|ad|b")
    await twice("a tab dropped in the other half goes there and shows", [A, B], { $0.drop(C, .into(1)) }, "a c!", groups: "ad|cb")
    await twice("the same with the cursor in that half", [A, B], cursor: 1, { $0.drop(C, .into(1)) }, "a c!", groups: "ad|cb")
    await twice("the tab on screen goes to the other half; its own shows the next", [A, B], { $0.drop(A, .into(1)) }, "c a!", groups: "cd|ab")
    await twice("the last tab of a half goes back: one view", [A, B], { $0.drop(B, .into(0)) }, "b!", groups: "bacd")
    await twice("the last tab of the left half goes right: one view", [A, B], tabs: [A, B], { $0.drop(A, .into(1)) }, "a!", groups: "ab")
    await twice("three halves: from the third into the first", [A, B, C], { $0.drop(C, .into(0)) }, "c! b", groups: "cad|b")
    await twice("three halves: from the first into the second", [A, B, C], cursor: 2, { $0.drop(A, .into(1)) }, "d a! c", groups: "d|ab|c")
    await twice("three halves: a waiting tab into the middle one", [A, B, C], { $0.drop(D4, .into(1)) }, "a d! c", groups: "a|db|c")
    await twice("the halves change places by a drag", [A, B], { $0.drop(B, .beside(0, .left)) }, "b! a", groups: "b|acd")
    await scene("no room for one more: it says so and changes nothing", await world([A, B]) { $0.room = 2 }, { $0.drop(C, .beside(1, .right)) }, "a! b", says: "prea îngustă")

    // Clicks inside the groups
    var w = await world([A, B], tabs: [A, B, C, D4]) { $0.canPress = false }
    await scene("a waiting tab in the right half", w, { $0.drop(C, .into(1)) }, "a c!", groups: "ad|cb")
    await scene("a click on it opens it in its own half", w, { $0.open(B) }, "a b!", groups: "ad|bc")
    await scene("a click on a tab of the left half opens it there", w, { $0.open(D4) }, "d! b", groups: "da|bc")
    await scene("then again one of the right half, whose opener is gone from the screen", w, { $0.open(C) }, "d c!", groups: "da|cb")
    await scene("the × of the tab on screen shows the next one of its half", w, { $0.close(C) }, "d b!", groups: "da|b", closed: [C])
    await scene("the × of the last tab of a half closes the half", w, { $0.close(B) }, "d!", groups: "da", closed: [C, B])
    await twice("the × of the left half's last tab", [A, B], tabs: [A, B], { $0.close(A) }, "b!", groups: "b", closed: [A])
    await twice("the × of the middle one of three", [A, B, C], tabs: [A, B, C], { $0.close(B) }, "a! c", groups: "a|c", closed: [B])
    await twice("a tab opens", [A], { $0.open(B) }, "b!", groups: "bacd")
    await twice("a click on the other half's tab moves the cursor there", [A, B], { $0.open(B) }, "a b!")
    await twice("the square: one view with the half of the cursor", [A, B, C], cursor: 1, { $0.toggle() }, "b!", groups: "bacd")
    await twice("the square again: the next tab beside", [A], { $0.toggle() }, "a b!", groups: "acd|b")
    await twice("the arrows change the halves", [A, B], cursor: 1, { $0.move(.left) }, "b! a", groups: "b|acd")
    await twice("the arrows with three halves", [A, B, C], { $0.move(.right) }, "b a! c", groups: "b|ad|c")
    await scene("the arrow at the edge says so", await world([A, B], cursor: 1), { $0.move(.right) }, "a b!", says: "Nu se poate muta")
    await twice("close the others, from a split", [A, B], { $0.closeOthers(A) }, "a!", closed: [B, C, D4])
    await twice("close the others, from a waiting tab", [A, B], { $0.closeOthers(C) }, "c!", closed: [A, B, D4])
    await twice("the × of the tab on screen", [A], { $0.close(A) }, "b!", closed: [A])
    await twice("the × of a tab behind changes nothing on screen", [A], { $0.close(C) }, "a!", closed: [C])
    await twice("the × of the last tab opens a new session", [A], tabs: [A], { $0.close(A) }, "new!", closed: [A])
    await scene("the square with only one tab says so", await world([A], tabs: [A]), { $0.toggle() }, "a!", says: "Deschide încă o sesiune")

    // Quick hands: nothing is left out
    await twice("three × in a row", [A], { $0.close(A); $0.close(B); $0.close(C) }, "d!", closed: [A, B, C])
    await twice("two drops in a row", [A], { $0.drop(B, .beside(0, .right)); $0.drop(C, .beside(1, .right)) }, "a b c!", groups: "ad|b|c")
    await twice("a drop, and at once back", [A], { $0.drop(B, .beside(0, .right)); $0.drop(B, .into(0)) }, "b!", groups: "bacd")
    await twice("two new sessions in a row are one", [A], { $0.openNew(); $0.openNew() }, "new!")
    for gap in [0.005, 0.03, 0.08, 0.2] {
        for can in [false, true] {
            func cut(_ name: String, _ halves: [String?], cursor: Int = 0, _ first: (Director) -> Void, _ second: (Director) -> Void, _ picture: String, closed: Set<String> = []) async {
                let w = await world(halves, cursor: cursor, tabs: [A, B, C, D4]) { $0.canPress = can; $0.lookTakes = 0.01; $0.opensLate = 2; $0.tardy = 0.2 }
                first(w.director)
                try? await Task.sleep(for: .seconds(gap))
                second(w.director)
                await w.done()
                await w.director.look()
                check("\(name), after \(gap) s\(can ? "" : ", with no permission")", w.claude.picture == picture && Set(w.closed.keys) == closed && w.claude.said.isEmpty, "window «\(w.claude.picture)» closed \(w.closed.keys) said \(w.short)\n     \(w.claude.notes.suffix(14).joined(separator: "\n     "))")
            }
            await cut("a click during a drop", [A], { $0.drop(B, .beside(0, .left)) }, { $0.keepOnly(C) }, "c!")
            await cut("a × during a drop", [A, B], { $0.drop(C, .beside(0, .right)) }, { $0.close(B) }, "a c!", closed: [B])
            await cut("a drop during a ×", [A, B], { $0.close(B) }, { $0.drop(C, .beside(0, .right)) }, "a c!", closed: [B])
            if can { await cut("a new session during a drop: in the new half, which has the cursor", [A], { $0.drop(B, .beside(0, .right)) }, { $0.openNew() }, "a new!") }
            await cut("a new session during a drop on the left", [A, B], { $0.drop(C, .into(0)) }, { $0.openNew() }, "new! b")
        }
    }

    // A session that has only just started refuses at first
    for tries in [1, 3, 9] {
        w = await world([A, B], tabs: [A, B, C, D4]) { $0.early = [A: tries, C: tries] }
        await scene("a session that has only just started is asked again, \(tries) times", w, { $0.drop(A, .beside(0, .right)) }, "c a! b")
        check("and nobody is told of a fault", w.claude.said.isEmpty, w.claude.said)
    }
    w = await world([A], tabs: [A, B, C]) { $0.early = [A: 999] }
    w.director.drop(B, .beside(0, .right)); await w.done()
    check("one that never gets to know the app does not hold the bar for ever", w.director.goal == nil && !w.claude.said.isEmpty && w.claude.picture == "a!", "\(w.claude.picture) \(w.claude.said)")
    w = await world([A], tabs: [A, B, C])
    w.director.drop(B, .beside(0, .right)); await w.done()
    let opened = w.claude.notes.count
    w.director.drop(B, .into(0)); await w.done()
    check("the half with the cursor is not asked to close in vain", w.claude.picture == "b!" && !w.claude.notes.dropFirst(opened).contains { $0.contains("close refused") }, w.claude.notes)
    w = await world([A], tabs: [A, B, C])
    await w.director.look()
    let looked = w.claude.looks
    w.director.drop(B, .beside(0, .right))
    let ahead = w.director.way.steps
    await w.done()
    check("one more half opens with no look before", ahead == 1 && w.claude.picture == "a b!" && w.claude.looksAtSplit == looked, (ahead, looked, w.claude.looksAtSplit))

    for (halves, drop, steps, isRough) in [([A, B], Drop.into(1), 2, true), ([A], .beside(0, .right), 1, false), ([A, B], .beside(1, .right), 1, false)] {
        w = await world(halves, tabs: [A, B, C])
        await w.director.look()
        w.director.drop(C, drop)
        let way = w.director.way
        await w.done()
        check("\(halves.count) halves, c \(drop): what the app has to do is known at the drop", way.steps == steps && way.isRough == isRough && w.director.way.steps == 0, way)
    }

    w = await world([A], tabs: [A, B, C])
    w.files = w.files.map { $0.id == C ? Session(id: C, title: "Un titlu numai al meu", createdAt: $0.createdAt, focusedAt: $0.focusedAt) : $0 }
    w.claude.refusedIds = [C: "Refused: session «Un titlu numai al meu» was not shown"]
    w.director.drop(C, .beside(0, .right)); await w.done()
    check("no title of a session comes into the journal", w.claude.notes.contains { $0.contains("split refused") } && !w.claude.notes.contains { $0.contains("numai al meu") }, w.claude.notes.filter { $0.contains("refused") })

    // A session started from the phone: the app wants the person's own hand
    for halves in [[A], [A, B]] {
        w = await world(halves, tabs: [A, B, C]) { $0.refusedIds = [C: "Refused: session c was not shown. Only the user's own approval on the card that the Claude app on this computer shows counts for this split"] }
        let was = w.claude.picture
        w.director.drop(C, .beside(halves.count - 1, .right)); await w.done(); await w.director.look()
        let asked = w.claude.notes.filter { $0.contains("split refused") }.count
        check("\(halves.count) halves: when the app wants the person's own hand, the bar says how and asks nobody else",
              w.claude.picture == was && asked == 1 && w.claude.said == ["Claude nu lasă bara aici. Trage sesiunea din lista din stânga"] && w.director.goal == nil, (w.claude.picture, asked, w.claude.said))
    }

    // The app looks for its command, and the person clicks meanwhile
    for lost in [0, 1] {
        let say = lost == 0 ? "" : ", and the command is not found"
        w = await world([A, B], cursor: 1, tabs: [A, B, C]) { $0.halves[1].by = nil; $0.lostPresses = lost; $0.pressTakes = 0.2; $0.lookTakes = 0.005 }
        w.claude.duringPress = { [w] in w.director.keepOnly(C) }
        w.director.close(B); await w.done(); await w.director.look()
        check("a click during a × by the menu" + say, w.claude.picture == "c!" && w.claude.said.isEmpty, "\(w.claude.picture) \(w.claude.said)")
        w = await world([A, B], cursor: 1, tabs: [A, B, C]) { $0.lostPresses = lost; $0.pressTakes = 0.2; $0.lookTakes = 0.005 }
        w.claude.duringPress = { [w] in w.director.keepOnly(C) }
        w.director.openNew(); await w.done(); await w.director.look()
        check("a click during a new session" + say, w.claude.picture == "c!" && w.claude.said.isEmpty, "\(w.claude.picture) \(w.claude.said)")
    }

    // New sessions
    w = await world([A])
    await scene("new session: it opens and has a tab after the old one", w, { $0.openNew() }, "new!", tabs: [A, N, B, C])
    w.claude.halves[0].id = "local_n"; w.claude.halves[0].text = false
    await w.director.look()
    check("new session: the first message keeps the tab in place", w.director.tabs() == [A, "local_n", B, C] && w.director.draft == nil, w.director.tabs())
    w = await world([A])
    w.claude.halves[0].id = nil
    await w.director.look()
    check("new session opened in the app itself: the same tab", w.director.tabs() == [A, N, B, C], w.director.tabs())
    await scene("and it goes when the person leaves it", w, { $0.open(B) }, "b!", tabs: [A, B, C])
    w = await world([A])
    w.director.openNew(); await w.done()
    await scene("one opened from the bar stays while another tab is on screen", w, { $0.open(C) }, "c!", tabs: [A, N, B, C])
    await scene("a click on it goes back to it", w, { $0.open(N) }, "new!", tabs: [A, N, B, C])
    await scene("its × goes back to the tab it came from", w, { $0.close(N) }, "a!", tabs: [A, B, C])
    // In the half where the person works, as in an editor
    await scene("in the right half: a new tab there, after the one that was on screen", await world([A, B], cursor: 1, tabs: [A, B, C, D4]), { $0.openNew() }, "a new!", groups: "acd|1b", tabs: [A, B, "draft:1", C, D4])
    await scene("in the left half", await world([A, B], cursor: 0), { $0.openNew() }, "new! b", groups: "Nac|b", tabs: [A, N, B, C])
    await scene("in the middle one of three", await world([A, B, C], cursor: 1, tabs: [A, B, C, D4]), { $0.openNew() }, "a new! c", groups: "ad|1b|c")
    for history in [true, false] {
        let say = history ? "" : ", in an app with no way back"
        w = await world([A, B, C], cursor: 1, tabs: [A, B, C, D4]) { $0.hasHistory = history }
        w.director.openNew(); await w.done()
        await scene("the old tab of that half comes back by a click" + say, w, { $0.open(B) }, "a b! c", groups: "ad|b|c", tabs: [A, B, C, D4])
        w.director.openNew(); await w.done()
        await scene("and by the × of the empty one" + say, w, { $0.close("draft:1") }, "a b! c", groups: "ad|b|c", tabs: [A, B, C, D4])
        w = await world([A, B], cursor: 1, tabs: [A, B, C, D4]) { $0.hasHistory = history }
        w.director.openNew(); await w.done()
        await scene("a tab of the other half goes among those of the empty one" + say, w, { $0.drop(D4, .into(1)) }, "a d!", groups: "ac|db")
    }
    w = await world([A, B], cursor: 1, tabs: [A, B, C, D4])
    w.director.openNew(); await w.done()
    await scene("twice is once", w, { $0.openNew() }, "a new!", groups: "acd|1b")
    w.claude.halves[1].id = "local_n"; w.files.append(Session(id: "local_n", title: "Nouă", createdAt: Date().timeIntervalSince1970 * 1000, focusedAt: 0))
    await w.director.look()
    check("its first message: the same tab, in the same place and half", w.director.tabs() == [A, B, "local_n", C, D4] && w.groups == "acd|nb" && w.director.sprouts.isEmpty, "\(w.director.tabs()) \(w.groups)")
    await scene("and the tab behind it still opens there", w, { $0.open(B) }, "a b!", groups: "acd|bn")
    w = await world([A, B], cursor: 1, tabs: [A, B, C]) { $0.answersQuestion = false }
    w.director.openNew(); await w.done(); w.claude.halves[1].text = true
    w.director.open(B); await w.done(); await w.director.look()
    check("text in it is not thrown away: the app asks, and after a no it stays", w.claude.picture.hasPrefix("a text") && w.director.goal == nil && w.director.tabs().contains("draft:1"), "\(w.claude.picture) \(w.claude.presses)")
    w = await world([A, B], cursor: 1) { $0.unsaved = [B] }
    w.director.openNew(); await w.done()
    check("a session with something unsaved: the bar says that Claude may ask", w.claude.picture == "a b!" && w.short.contains("Claude te întreabă") && w.director.goal == nil, "\(w.claude.picture) \(w.short)")
    w = await world([A, B], cursor: 1) { $0.canPress = false }
    w.director.openNew(); await w.done()
    check("with no permission it asks for it, and opens nothing in the wrong half", w.claude.picture == "a b!" && w.claude.askedForMenu == 1 && w.claude.links.isEmpty && w.director.goal == nil)
    w = await world([A, B], cursor: 1, tabs: [A, B, C]) { $0.isExpanded = true }
    await scene("a half that fills the window gets it too", w, { $0.openNew() }, "a new!")
    // What the reviewers found
    w = await world([A, B], tabs: [A, B, C, D4])
    w.claude.cursor = 1; w.director.hint(B)
    await scene("a click into the other half, and + before the layout tells: it opens there", w, { $0.openNew() }, "a new!", groups: "acd|1b")
    w = await world([A, B], cursor: 1, tabs: [A, B, C, D4])
    w.claude.cursor = 0; w.director.hint(A)
    await scene("the same the other way", w, { $0.openNew() }, "new! b", groups: "Nacd|b")
    w = await world([A, B, C], cursor: 2, tabs: [A, B, C, D4])
    w.director.openNew(); await w.done()
    w.claude.personActs(5, ""); await w.director.look()
    check("a half before it closes in the app: the new one keeps its place and its tabs", w.claude.picture == "a new!" && w.groups == "abd|1c" && w.director.sprouts.keys.sorted() == ["draft:1"], "\(w.claude.picture) \(w.groups) \(w.director.sprouts)")
    await scene("and its × goes back to the tab it covered", w, { $0.close("draft:1") }, "a c!", groups: "abd|c")
    w = await world([A, B, C], cursor: 1, tabs: [A, B, C, D4])
    w.director.openNew(); await w.done(); w.director.open(C); await w.done(); w.director.openNew(); await w.done()
    let twoNew = w.claude.picture + " " + w.groups
    w.claude.cursor = 1; await w.director.look(); w.claude.personActs(2, ""); await w.director.look()
    check("two new ones, and the app closes the first: the second keeps its own", w.claude.picture == "a! new" && w.director.sprouts["draft:1"]?.after == C && w.groups.hasSuffix("1c"), "\(twoNew) → \(w.claude.picture) \(w.groups) \(w.director.sprouts)")
    w = await world([A, B], cursor: 1, tabs: [A, B, C, D4])
    _ = w.claude.pressNow(.newHere); await w.director.look()
    check("one opened with the app's own command has the same place", w.director.tabs() == [A, B, "draft:1", C, D4] && w.groups == "acd|1b", "\(w.director.tabs()) \(w.groups)")
    w = await world([A, B], tabs: [A, B, C, D4])
    w.claude.cursor = 1; w.director.hint(B); w.director.open(A)
    check("the bar follows a click at once, everywhere", w.director.groups.focus == A)
    await w.done()
    w = await world([A, B], cursor: 1, tabs: [A, B, C])
    w.director.openNew(); await w.done(); w.claude.clearPresses()
    let went = w.claude.time
    w.director.close("draft:1"); await w.done()
    check("the × of the new tab with the cursor does not send the cursor around", w.claude.presses == [.back] && w.claude.picture == "a b!", "\(w.claude.presses) \(w.claude.time - went)")
    for gap in [0.0, 0.02, 0.05, 0.1, 0.2] {
        func soon(_ name: String, _ second: (Director) -> Void, _ picture: String, news: Int = 1) async {
            let w = await world([A, B], cursor: 1, tabs: [A, B, C, D4]) { $0.lookTakes = 0.05 }
            w.director.openNew()
            if gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
            second(w.director)
            await w.done(); await w.director.look(); await w.done()
            check("\(name), \(gap) s after +", w.claude.picture == picture && w.claude.presses.filter { $0 == .newHere }.count <= news && w.claude.said.isEmpty && w.director.goal == nil, "«\(w.claude.picture)» \(w.claude.presses) \(w.short)\n     \(w.claude.notes.suffix(12).joined(separator: "\n     "))")
        }
        await soon("a click on the other half keeps the new session", { $0.open(A) }, "a! new")
        await soon("a second + does nothing more", { $0.openNew() }, "a new!")
        await soon("a click on the tab it covers brings that back", { $0.open(B) }, "a b!")
        await soon("another tab of that half", { $0.drop(C, .into(1)) }, "a c!")
        await soon("the halves change places", { $0.move(.left) }, "new! a")
    }
    w = await world([A, B, C], cursor: 0, tabs: [A, B, C, D4])
    (w.claude.halves[1].col, w.claude.halves[1].row, w.claude.halves[2].col) = (0, 1, 1); w.claude.cursor = 1
    await w.director.look()
    await scene("two sessions one under the other: + for the lower one opens there", w, { $0.openNew() }, "a new! c")
    w = await world([A, B], cursor: 1, tabs: [A, B, C, D4]) { $0.unsaved = [B]; $0.answersQuestion = false }
    w.director.openNew(); await w.done()
    w.claude.halves[1].id = nil; w.claude.hasQuestion = false; w.claude.unsaved = []
    await w.director.look()
    check("a new session that comes late, after a question, still has its place", w.director.tabs() == [A, B, "draft:1", C, D4] && w.groups == "acd|1b", "\(w.director.tabs()) \(w.groups)")
    w.claude.clearSaid()
    w.director.seat(["draft:1", A, B, C, D4])
    let atFront = w.director.tabs()
    w.director.seat([A, B, C, D4, "draft:1"])
    check("its tab goes where the person puts it", w.director.tabs() == [A, B, C, D4, "draft:1"] && atFront == ["draft:1", A, B, C, D4], "\(atFront) \(w.director.tabs())")
    await scene("and it still goes back to the tab it covered", w, { $0.close("draft:1") }, "a b!", groups: "acd|b")
    await scene("a click on the empty place above a half brings the cursor there", await world([A, B]), { $0.pick(1) }, "a b!")
    await scene("and above the half that has it, nothing", await world([A, B]), { $0.pick(0); $0.pick(7) }, "a! b")
    await scene("the × of an old tab leaves the new session on screen", await world([nil]), { $0.close(A) }, "new!", closed: [A])
    await scene("the × of the only, empty tab does nothing", await world([nil], tabs: []), { $0.close(N) }, "new!")
    await scene("a new session in the right half, made in the app: its × ", await world([A, nil], cursor: 1), { $0.close("draft:1") }, "a!")
    await scene("the cursor goes to the one of the main half, also with no permission", await world([A, B], cursor: 0) { $0.canPress = false }, { $0.openNew() }, "new! b")
    await scene("and when it stood there already, through another session", await world([nil, B], cursor: 1) { $0.canPress = false }, { $0.open(N) }, "new! b")
    w = await world([nil, B], cursor: 1, tabs: [B]) { $0.canPress = false }
    w.director.openNew(); await w.done()
    check("without the cursor it is not shown as current, and the bar asks for the permission", w.claude.picture == "new b!" && w.claude.askedForMenu >= 1 && w.director.goal == nil && w.director.picture?.current == B, w.claude.picture)

    // Text that the person typed
    func typed(_ w: World) async -> World {
        w.director.openNew(); await w.done()
        w.claude.mainText = true; w.claude.halves[0].text = true
        return w
    }
    await scene("a tab dropped on the right of a new session: its text stays on the left", await typed(await world([A])), { $0.drop(B, .beside(0, .right)) }, "text b!", tabs: [A, N, B, C])
    await scene("on the left", await typed(await world([A])), { $0.drop(B, .beside(0, .left)) }, "b! text", tabs: [A, N, B, C])
    w = await typed(await world([A]) { $0.canPress = false })
    await scene("on the left with no permission: the sides are changed, the text is there", w, { $0.drop(B, .beside(0, .left)) }, "text b!", tabs: [A, N, B, C])
    w = await typed(await world([A])); w.director.open(A); await w.done()
    await scene("the new session's tab dragged beside another brings its text", w, { $0.drop(N, .beside(0, .right)) }, "a text!", tabs: [A, N, B, C])
    w = await typed(await world([A])); w.director.open(A); await w.done()
    await scene("the same on the left", w, { $0.drop(N, .beside(0, .left)) }, "text! a", tabs: [A, N, B, C])
    w = await typed(await world([A, B]))
    await scene("a third half beside a new session", w, { $0.drop(C, .beside(0, .right)) }, "text c! b", groups: "Na|c|b")
    await scene("with no third session, both are there and the text keeps its tab", await typed(await world([nil], tabs: [B])), { $0.drop(B, .beside(0, .right)) }, "b new!")
    w = await typed(await world([A])); w.director.open(A); await w.done()
    w.files.append(Session(id: "local_y", title: "y", createdAt: Date().timeIntervalSince1970 * 1000 + 60_000, focusedAt: 1)); w.tabs.append("local_y")
    w.director.open(N); await w.done()
    await scene("a younger session is not taken for the new one", w, { $0.open("local_y") }, "y!", tabs: [A, N, B, C, "local_y"])
    w = await world([A, nil], cursor: 1) { $0.halves[1].text = true }
    await scene("text in a right half is never thrown away: one press, then the person answers", w, { $0.keepOnly(A) }, "a text!", says: "Răspunde la întrebarea")
    check("and only one press; its tab is there", w.claude.presses.filter { $0 == .close }.count == 1 && w.director.tabs().contains("draft:1"))
    w.claude.hasQuestion = false
    w.director.open(A); await w.done()
    check("after «keep editing» the bar works at once", w.claude.picture == "a! text", w.claude.picture)
    await scene("a new session on the right cannot stay alone yet, and nothing is closed for it", await world([A, nil], cursor: 1) { $0.halves[1].text = true }, { $0.toggle() }, "a text!", says: "abia după primul mesaj")
    await scene("a drop between a session and such a new one never touches it", await world([A, nil], cursor: 1) { $0.halves[1].text = true; $0.canPress = false }, { $0.drop(B, .beside(0, .right)) }, "a text b!")
    await scene("with the permission it even stands in the middle", await world([A, nil], cursor: 1) { $0.halves[1].text = true }, { $0.drop(B, .beside(0, .right)) }, "a b! text")

    // When something is in the way
    await scene("a half the person opened in the app: with no permission a third one comes at the end", await world([A, B]) { $0.canPress = false; $0.halves[1].by = nil }, { $0.drop(C, .beside(0, .right)) }, "a b c!", groups: "a|b|c")
    w = await world([A, B]) { $0.canPress = false; $0.halves[1].by = nil }
    await scene("closing such a half needs the permission: the bar asks, the tab stays", w, { $0.close(B) }, "a! b", closed: [])
    check("it asked once", w.claude.askedForMenu == 1)
    await scene("unsaved work in a half is never taken away", await world([A, B]) { $0.unsaved = [B] }, { $0.drop(C, .into(1)) }, "a! b", says: "nesalvat")
    await scene("unsaved work, and a drop in the middle: the new one comes after it", await world([A, B]) { $0.unsaved = [B] }, { $0.drop(C, .beside(0, .right)) }, "a c! b")
    await scene("a session on screen that is asleep: a third one helps", await world([A]) { $0.asleep = [A] }, { $0.drop(B, .beside(0, .right)) }, "a b!", groups: "ac|b")
    await scene("asleep, and there are only two", await world([A], tabs: [A, B]) { $0.deafHosts = [A]; $0.canPress = false }, { $0.drop(B, .beside(0, .right)) }, "b! a")
    await scene("nobody answers: the bar says so and shows the truth", await world([A]) { $0.deafHosts = [A, B, C] }, { $0.drop(B, .beside(0, .right)) }, "a!", groups: "abc", says: "A doua jumătate")
    await scene("a dialog is open: it says what to do", await world([A]) { $0.isRefusing = "Refused: a dialog or menu is open in the window" }, { $0.drop(B, .beside(0, .right)) }, "a!", groups: "abc", says: "Închide întâi")
    await scene("a slow window is waited for", await world([A]) { $0.opensLate = 3 }, { $0.open(B) }, "b!")
    await scene("from another part of the app a tab opens", await world([A]) { $0.isCode = false }, { $0.open(B) }, "b!")
    w = await world([A, B])
    w.claude.goSilentAfter = 0
    await scene("no answer: the half and its tab stay", w, { $0.close(B) }, "a! b", says: "nu a răspuns")
    w.claude.goSilentAfter = -1; await w.director.look()
    check("and the tab is back", w.director.tabs().contains(B))
    w = await world([A, B])
    w.claude.isMute = true; w.claude.asleep = [A, B]
    await w.director.look()
    check("silence does not wipe out what is known", w.director.screen?.panes.count == 2)
    w.director.reset()
    check("another run of the app does", w.director.screen == nil && w.director.goal == nil)
    w = await world([A, B], tabs: [A, B, C, D4]); w.director.drop(C, .into(1))
    check("the bar shows the new place at once, before the window is ready", w.groups == "ad|cb" && w.director.picture?.keys == [A, C])
    await w.done()
    let kept = try! JSONDecoder().decode(Board.self, from: JSONEncoder().encode(w.director.board))
    let again = World([A, C], tabs: [A, B, C, D4]); again.director.restore(kept, openers: w.director.openers); await again.director.look()
    check("a restart of the bar keeps the groups", again.groups == "ad|cb", again.groups)

    // MARK: what the review found
    // A half that the person opened in the app, with no permission: the bar asks, once, and never does nothing in silence.
    for (name, deed) in [("a drag", { $0.drop(B, .beside(0, .left)) }), ("an arrow", { $0.move(.left) }), ("the square", { $0.toggle() }), ("a ×", { $0.close(A) })] as [(String, (Director) -> Void)] {
        let w = await world([A, B], cursor: 1, tabs: [A, B]) { $0.canPress = false; $0.halves[1].by = nil }
        deed(w.director); await w.done(); await w.director.look()
        check("\(name) that only the menu can do asks for the permission", w.claude.askedForMenu == 1 && w.claude.said.isEmpty && w.claude.picture.replacingOccurrences(of: "!", with: "") == "a b", "\(w.claude.picture) \(w.short) \(w.claude.askedForMenu)")
    }
    // A session that is not on screen, and once opened a half, comes to close it, and may not: the pressed tab stays all the same.
    for cursor in 0...2 { for isReal in [false, true] {
        let w = await world([A, B, C], cursor: cursor, tabs: [A, B, C, E5]) { $0.canPress = false; $0.halves[1].by = isReal ? E5 : nil; $0.halves[2].by = nil }
        w.director.close(E5); await w.done()
        w.director.restore(nil, openers: [B: E5]); await w.director.look()
        w.director.close(A); await w.done(); await w.director.look()
        let keys = Set(w.claude.screen.keys)
        check("a × that cannot be, through an old session\(isReal ? " that may" : ""): no old session stays in its place", !keys.contains(E5) && keys.isSuperset(of: isReal ? [C] : [A, B, C]) && (isReal || w.director.tabs().contains(A)) && w.director.goal == nil, "\(w.claude.picture) \(w.groups) \(w.short)\n\(w.claude.notes.suffix(12).joined(separator: "\n"))")
    } }
    for at in 0...2 { for cursor in 0...2 {
        let w = await world([A, B, C], cursor: cursor, tabs: [A, B, C]) { $0.canPress = false; $0.halves[1].by = nil; $0.halves[2].by = nil }
        let was = w.claude.picture
        w.director.close([A, B, C][at]); await w.done(); await w.director.look()
        check("a × that needs the permission leaves the cursor where the person types", w.claude.picture == was, "\(was) → \(w.claude.picture)")
    } }
    do {
        await scene("the × of the first half beside an empty new session: the one after it takes over", await world([A, nil, C], cursor: 0, tabs: [A, C]) { $0.halves[1].by = nil; $0.halves[2].by = nil }, { $0.close(A) }, "new! c")
        let shy = await world([A, nil, C], cursor: 0, tabs: [A, C]) { $0.canPress = false; $0.halves[1].by = nil; $0.halves[2].by = nil }
        shy.director.close(A); await shy.done(); await shy.director.look()
        check("the same with no permission: it asks for it", shy.claude.askedForMenu == 1 && shy.claude.said.isEmpty && shy.director.tabs().contains(A), "\(shy.claude.picture) \(shy.short) \(shy.claude.askedForMenu)")
        let slow = await world([A, B, C], cursor: 1, tabs: [A, B, C]) { $0.halves[1].by = nil; $0.halves[2].by = nil; $0.deafHosts = [A, C] }
        let begun = slow.claude.time
        slow.director.close(B); await slow.done()
        check("with the permission a × waits for no sleeping session", slow.claude.time - begun < 2 && slow.claude.screen.keys == [A, C], "\(slow.claude.time - begun) s, \(slow.claude.picture)")
        for late in 0...7 {
            let w = await world([A, B], tabs: [A, B, C]) { $0.lateCloses = late }
            w.director.close(B); await w.done(); await w.director.look()
            check("\(late) answers that come too late: the × closes all the same, and asks for nothing", w.claude.screen.keys == [A] && w.claude.askedForMenu == 0 && w.claude.said.isEmpty, "\(w.claude.picture) \(w.short) asked \(w.claude.askedForMenu)")
        }
    }

    // Halves that the person opened by hand, each closed by its ×: only the menu can do it.
    for at in 0...2 { for cursor in 0...2 {
        let ids = [A, B, C], left = ["b c", "a c", "a b"][at]
        func bare(_ w: World) -> String { w.claude.picture.replacingOccurrences(of: "!", with: "") }
        let w = await world(ids, cursor: cursor, tabs: ids) { $0.halves[1].by = nil; $0.halves[2].by = nil }
        w.director.close(ids[at]); await w.done(); await w.director.look()
        check("three halves opened by hand, the cursor in \(cursor + 1): the × of \(at + 1) closes it", bare(w) == left && !w.director.tabs().contains(ids[at]) && w.claude.said.isEmpty && w.claude.askedForMenu == 0, "\(w.claude.picture) \(w.short) \(w.claude.presses)")
        let shy = await world(ids, cursor: cursor, tabs: ids) { $0.canPress = false; $0.halves[1].by = nil; $0.halves[2].by = nil }
        shy.director.close(ids[at]); await shy.done(); await shy.director.look()
        check("with no permission it asks for it, and the tab stays", bare(shy) == "a b c" && shy.director.tabs().count == 3 && shy.claude.askedForMenu == 1, "\(shy.claude.picture) \(shy.short) \(shy.claude.askedForMenu)")
        // The person switches it on, and clicks again.
        shy.claude.canPress = true
        shy.director.close(ids[at]); await shy.done(); await shy.director.look()
        check("once it is given, the same × closes it", bare(shy) == left && !shy.director.tabs().contains(ids[at]), "\(shy.claude.picture) \(shy.short) \(shy.claude.presses)")
    } }
    for can in [false, true] {
        let p = can ? "" : ", with no permission"
        func set(_ more: @escaping (PretendClaude) -> Void = { _ in }) -> (PretendClaude) -> Void { { $0.canPress = can; more($0) } }
        let four = [A, B, C, D4]
        await scene("unsaved work is named, not the permission" + p, await world([A, B], tabs: [A, B], set { $0.unsaved = [B] }), { $0.close(A) }, "a! b", says: "nesalvat")
        await scene("a drop between a new session and the only other one" + p, await world([nil, B], tabs: [B, D4], set { $0.halves[1].by = B }), { $0.drop(D4, .beside(0, .right)) }, can ? "new d! b" : "new b d!")
        await scene("the app refuses the third half: the second one comes back" + p, await world([A, B], tabs: four, set { $0.refusedIds = [C: "Refused: session is archived; unarchive it first."] }), { $0.drop(C, .beside(0, .right)) }, "a! b", groups: "acd|b", says: "arhivată")
        await scene("also when the tab was dropped into a half" + p, await world([A, B], tabs: four, set { $0.refusedIds = [C: "Refused: session is archived; unarchive it first."] }), { $0.drop(C, .into(1)) }, "a! b", groups: "acd|b", says: "arhivată")
        let lone = await typed(await world([A], set { $0.deafHosts = [A, C] }))
        lone.director.drop(B, .beside(0, .right)); await lone.done(); await lone.director.look()
        check("when nobody can split, the text keeps its tab" + p, lone.director.tabs().contains(N) && (can ? lone.claude.picture.hasPrefix("b ") : lone.claude.picture == "text!" && lone.claude.askedForMenu == 1), "\(lone.claude.picture) \(lone.short)")
        let away = await world([D4, B], tabs: four, set { $0.halves[1].by = A; $0.unsaved = [B] })
        away.director.restore(nil, openers: [B: A])
        await scene("a visitor goes away when it could not help" + p, away, { $0.drop(C, .into(1)) }, can ? "d b!" : "d! b", says: can ? "Răspunde la întrebarea" : "nesalvat")
        await scene("Expand: a drop at the edge of the half that fills the window" + p, await world([A, B], cursor: 1, set { $0.isExpanded = true }), { $0.drop(C, .beside(1, .right)) }, "a b c!", groups: "a|b|c")
        await scene("Expand: a drop into it" + p, await world([A, B], cursor: 1, set { $0.isExpanded = true }), { $0.drop(C, .into(1)) }, "a c!", groups: "a|cb")
        await scene("Expand: a click on the tab of the hidden half never swaps the halves" + p, await world([A, B], set { $0.isExpanded = true }), { $0.open(B) }, "a b!", groups: "ac|b")
        await scene("Expand: a click on a waiting tab" + p, await world([A, B], set { $0.isExpanded = true }), { $0.open(C) }, "c! b", groups: "ca|b")
        await scene("a new session on the right gets another number when a half goes" + p, await world([A, B, nil], tabs: [A, B], set()), { $0.close(B) }, "a! new", closed: [B])
        await scene("and a drop beside it arrives" + p, await world([A, B, nil], set()), { $0.drop(C, .into(1)) }, can ? "a c! new" : "a new c!")
        await scene("a close that came too late is tried again" + p, await world([A, B], set { $0.lateCloses = 1 }), { $0.drop(C, .into(1)) }, "a c!", groups: "a|cb")
        await scene("a session that may arrange only itself: another one does it" + p, await world([A], tabs: four, set { $0.ownOnly = [A] }), { $0.drop(C, .beside(0, .right)) }, "a c!")
        await scene("also with two halves" + p, await world([A, B], tabs: four, set { $0.ownOnly = [A] }), { $0.drop(C, .beside(1, .right)) }, "a b c!")
        let moved = await world([A, B], set())
        moved.claude.halves[0].id = C; moved.director.hint(C)
        await scene("a click back, right after the app moved on" + p, moved, { $0.open(A) }, "a! b")
        func born(_ w: World) async -> World {
            let w = await typed(w)
            w.claude.halves[0].id = "local_n"; w.claude.halves[0].text = false; w.claude.mainText = false
            w.files.append(Session(id: "local_n", title: "n", createdAt: Date().timeIntervalSince1970 * 1000, focusedAt: 200)); w.tabs.append("local_n")
            return w
        }
        let one = await born(await world([A], set()))
        await scene("a click right after the first message leaves no empty tab" + p, one, { $0.open(B) }, "b!", tabs: [A, "local_n", B, C])
        let two = await born(await world([A, B], set())), before = two.claude.links.count
        await scene("the same with two halves" + p, two, { $0.open(B) }, "n b!")
        check("with one link only" + p, Array(two.claude.links[before...]) == [B], two.claude.links)
        let held = await born(await world([A], set()))
        await held.director.look()
        await scene("a new session that is born in the hand" + p, held, { $0.drop(N, .beside(0, .right)) }, "b n!", tabs: [A, "local_n", B, C])
        let stack = await world([A, B], set { $0.halves[1].col = 0; $0.halves[1].row = 1 })
        await scene("one above the other: it says that it cannot" + p, stack, { $0.drop(B, .beside(0, .right)) }, stack.claude.picture, says: "Nu se poate muta")
        for gap in [0.06, 0.28] {
            let mute = await world([A], set { $0.lookTakes = 0.03 })
            mute.claude.goSilentAfter = 0; mute.director.open(B)
            try? await Task.sleep(for: .seconds(gap))
            mute.director.open(C); await mute.done()
            check("a silent window: the last click counts, after \(gap) s\(p)", mute.claude.picture == "c!", mute.claude.picture)
        }
    }
    for wakes in [3.0, 6, 10] {
        let w = await world([A, B], tabs: [A, B, C, D4]) { $0.canPress = false }
        w.director.open(D4); await w.done()
        w.claude.asleep = [A]; w.claude.wakesIn = wakes
        await scene("the session that must close a half wakes up in \(Int(wakes)) s", w, { $0.drop(C, .into(1)) }, "d c!")
    }
    w = await world([A, D4], tabs: [A, B, C, D4]) { $0.canPress = false }
    var clock = 1000.0, shut: [String: Double] = [:]
    w.claude.cameOn = { [w] id in clock += 1; if let i = w.files.firstIndex(where: { $0.id == id }) { w.files[i].focusedAt = clock } }
    w.director.tabs = { [w] in strip(w.files, memory: Memory(closed: shut, order: w.tabs), screen: w.director.picture, draft: w.director.draft, sprouts: w.director.sprouts).tabs.map(\.id) }
    w.director.forget = { ids in clock += 1; ids.forEach { shut[$0] = clock } }
    w.director.changed = {}
    w.director.drop(B, .into(1)); await w.done()
    w.director.close(A); await w.done()
    w.director.open(D4); await w.done()
    check("a closed tab stays closed when its session comes to help", !w.director.tabs().contains(A) && w.claude.picture.hasSuffix("d!"), "\(w.director.tabs()) \(w.claude.picture)")

    // Claude starts again: the app shows one half only
    w = await world([A, B], tabs: [A, B, C, D4]); w.director.drop(D4, .into(1)); await w.done()
    w.director.reset(); w.claude.halves = [w.claude.halves[0]]; w.claude.halves[0].id = A
    await w.director.look()
    check("after a restart of Claude the bar offers the halves again", w.claude.offered != nil && w.claude.picture.hasPrefix("a"))
    w.claude.offered?(); await w.done()
    check("and one click brings them back, each with its tabs", w.claude.picture.hasPrefix("a") && w.claude.picture.contains("d") && w.groups == "ac|db", "\(w.claude.picture) \(w.groups)")
    w = await world([A, B]); w.director.reset(); await w.director.look()
    check("with nothing lost, nothing is offered", w.claude.offered == nil && w.claude.said.isEmpty)

    // The last look
    w = await world([A, B], tabs: [A, B, C, D4]); w.director.drop(D4, .into(1)); await w.done()
    w.director.reset()
    var blur = Screen(panes: [Pane(id: A, isFocused: true)], askedAt: Date()); blur.isGuess = true
    w.director.apply(blur); await w.director.look()
    check("after a restart, a guess from the log merges nothing and offers nothing", w.claude.offered == nil && w.groups.split(separator: "|").map { String($0.sorted()) } == ["ac", "bd"], w.groups)
    let night = World([A], tabs: [A, B, C, D4]); night.claude.isHere = false
    night.director.restore(kept, openers: nil); night.director.restore(Board(groups: [Group(tabs: [A, C], shown: [A], isMain: true), Group(tabs: [B, D4], shown: [D4])], focus: A), openers: nil)
    await night.director.look()
    let early = night.claude.offered == nil
    await night.claude.pause(200); night.claude.isHere = true; await night.director.look()
    check("the offer waits until the person is there", early && night.claude.offered != nil)
    for wait in [30, 80, 150] {
        let w = await world([A]) { $0.opensLate = 3; $0.lookTakes = 0.01 }
        w.director.open(C); try? await Task.sleep(for: .milliseconds(wait)); w.director.open(A); await w.done()
        for _ in 0..<5 { await w.director.look() }
        check("two quick clicks: the last one counts, after \(wait) ms", w.claude.picture == "a!", "\(w.claude.picture) \(w.claude.links)")
    }
    w = await world([A]); w.claude.halves[0].id = nil; w.director.hint(nil)
    await scene("back from a new session that was opened in the app a moment ago", w, { $0.open(A) }, "a!")
    var even = Edges(); even.drag(.cut(0), to: 1100, window: window, isSidebarHidden: false); let was70 = even.cuts; even.even()
    var again70 = Edges(); again70.restore(was70); var broken = Edges(); broken.restore([0.7, 0.2])
    check("equal again by a double click, the same after a restart of the bar", even.cuts == [0.5] && again70.cuts == was70 && was70 != [0.5] && broken.cuts == [0.5])

    // The lines between three halves
    var three = Edges(); three.fit(3)
    let seam = three.line(at: CGPoint(x: 701, y: 500), window: window, columns: 3, isSidebarHidden: false)
    three.drag(.cut(0), to: 760, window: window, isSidebarHidden: false)
    let cuts = three.inner(3); three.fit(3)
    check("a line between three halves is known and followed", seam == .cut(0) && abs(252 + cuts[0] * 1348 - 760) < 1 && abs(cuts[1] - 2 / 3) < 0.001 && three.inner(3) == cuts)
    three.fit(2); three.fit(3)
    check("another number of halves makes them equal again", abs(three.inner(3)[0] - 1 / 3) < 0.001)

    // MARK: small things on the bar
    check("a new session's tab can stand first", ids(Memory(since: 100), page, Draft(after: "", since: 1000, isKept: true)).first == N)
    let sliver = Layout(groups: [many], size: wide, scroll: [end.by - 80]) { _ in 200 }
    let cutTab = sliver.tabs.first { $0.frame.minX < 0 && $0.frame.maxX > 0 }!
    let left = Layout(groups: [many], size: wide, scroll: [end.by - 80 + cutTab.frame.maxX - 20]) { _ in 200 }
    check("a click on a tab that is cut off opens it, never closes it", left.hit(CGPoint(x: 10, y: 10)) == .tab(cutTab.tab.id), left.hit(CGPoint(x: 10, y: 10)) as Any)
    check("a tab dropped among another half's tabs stands where it was let go", split.order(names, dropping: "local_a", at: 505, in: 1) == ["local_a", "local_b", "local_c"] && split.order(names, dropping: "local_a", at: 900, in: 1) == ["local_b", "local_a", "local_c"])
    let view = BarView(frame: NSRect(x: 0, y: 0, width: 1200, height: 36))
    let twelve = Array(many.prefix(12))
    view.strip = Strip(groups: [twelve], current: "local_9")
    func isSeen() -> Bool { view.place.tabs.first { $0.tab.id == "local_9" }.map { view.place.rooms[$0.group].insetBy(dx: -1, dy: -1).contains($0.frame) } ?? false }
    let before9 = isSeen()
    view.strip = Strip(groups: [twelve.filter { $0.id != "local_2" }, [twelve[2]]], starts: [0, 640], shown: ["local_9", "local_2"], current: "local_9", isSplit: true)
    check("the current tab stays in sight when the window splits", before9 && isSeen())

    // The mouse itself: press, drag, let go
    @MainActor final class Hand: BarDelegate {
        var did: [String] = []
        func open(_ id: String) { did.append("open \(id)") }
        func openNew() { did.append("new") }
        func close(_ id: String) { did.append("close \(id)") }
        func reorder(_ ids: [String]) { did.append("order \(ids.map { $0.suffix(1) }.joined())") }
        func toggleSplit() { did.append("toggle") }
        func moveHalf(_ side: Side) -> Bool { true }
        func dragging(_ tab: Tab?, over group: Int?) {}
        func drop(_ id: String, on group: Int?, order ids: [String]?) { did.append("drop \(id.suffix(1)) on \(group.map(String.init) ?? "window") \(ids?.map { $0.suffix(1) }.joined() ?? "")") }
        func openBeside(_ id: String) { did.append("beside \(id)") }
        func menu(for id: String?) -> NSMenu { NSMenu() }
        func grab(_ pull: Pull, from: NSPoint) -> Bool { taken = from; did.append("grab \(pull)"); return true }
        var taken = NSPoint.zero
        func pull() {}
        func letGoOfWindow() { did.append("let go") }
        func fillScreen() { did.append("fill") }
        func pick(_ group: Int?) { did.append("pick \(group.map(String.init) ?? "-")") }
        func toggleExplorer() { did.append("explorer") }
        func pin(_ id: String) { did.append("pin \(id)") }
        func openFiles(_ paths: [String], in group: Int) { did.append("files \(paths) in \(group)") }
    }
    let hand = Hand(), host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
    let bar = BarView(frame: NSRect(x: 0, y: 364, width: 1000, height: 36))
    host.contentView!.addSubview(bar)
    bar.delegate = hand
    bar.strip = Strip(groups: halvesOf, starts: [0, 500], shown: ["local_a", "local_b"], current: "local_a", isSplit: true)
    func mouse(_ from: CGPoint, _ to: CGPoint) -> String {
        hand.did = []
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: 400 - p.y), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        bar.mouseDown(with: event(.leftMouseDown, from))
        for i in 1...4 { bar.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 4, y: from.y + (to.y - from.y) * CGFloat(i) / 4))) }
        bar.mouseUp(with: event(.leftMouseUp, to))
        return hand.did.joined(separator: ", ")
    }
    check("the hand: a tab of the left half let go among those of the right", mouse(CGPoint(x: 60, y: 15), CGPoint(x: 900, y: 15)) == "drop a on 1 cba", hand.did)
    check("the hand: a tab of the right half let go among those of the left", mouse(CGPoint(x: 530, y: 15), CGPoint(x: 5, y: 15)) == "drop b on 0 bac", hand.did)
    check("the hand: a tab let go over the chat", mouse(CGPoint(x: 60, y: 15), CGPoint(x: 700, y: 250)) == "drop a on window ", hand.did)
    check("the hand: a tab let go among its own", mouse(CGPoint(x: 60, y: 15), CGPoint(x: 400, y: 15)) == "order bca" || hand.did == ["order bca"] || hand.did == ["order cab"] || hand.did.first?.hasPrefix("order") == true, hand.did)
    check("the hand: a click that shakes a little is a click", mouse(CGPoint(x: 60, y: 15), CGPoint(x: 62, y: 17)) == "open local_a", hand.did)

    do {
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: 400 - p.y), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func paint() { let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!; bar.cacheDisplay(in: bar.bounds, to: rep) }
        let was = bar.strip
        bar.mouseDown(with: event(.leftMouseDown, CGPoint(x: 60, y: 15)))
        bar.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 300, y: 200)))
        paint()
        bar.strip = Strip(groups: [[Tab(id: "local_z", title: "Z", state: .idle)]], shown: ["local_z"], current: "local_z")
        paint(); hand.did = []
        bar.mouseUp(with: event(.leftMouseUp, CGPoint(x: 300, y: 200)))
        check("a tab that goes away while it is held is let go, with no crash", hand.did.isEmpty, hand.did)
        bar.strip = was; hand.did = []
        bar.mouseDown(with: event(.leftMouseDown, CGPoint(x: 60, y: 15)))
        bar.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 300, y: 200)))
        let cross = bar.place.tabs[0].frame
        let x = stride(from: cross.maxX, to: cross.minX, by: -2).first { bar.place.hit(CGPoint(x: $0, y: 15)) == .close(bar.place.tabs[0].tab.id) }!
        bar.mouseDown(with: event(.leftMouseDown, CGPoint(x: x, y: 15)))
        bar.mouseUp(with: event(.leftMouseUp, CGPoint(x: x, y: 15)))
        check("after a drag whose end got lost, a × closes", hand.did == ["close local_a"], hand.did)
        bar.strip = Strip(groups: [Array(many.prefix(12))], current: "local_1"); bar.note = "Nu se poate muta într-acolo"; paint(); hand.did = []
        let right = stride(from: bar.place.rooms[0].maxX - 10, to: 200, by: -5).first { x in if case .close = bar.place.hit(CGPoint(x: x, y: 15)) { return true }; return false }!
        bar.mouseDown(with: event(.leftMouseDown, CGPoint(x: right, y: 15)))
        bar.mouseUp(with: event(.leftMouseUp, CGPoint(x: right, y: 15)))
        check("a click on a note takes the note away, and touches no tab under it", bar.note == nil && hand.did.isEmpty, hand.did)
        bar.note = nil; bar.strip = was
    }

    // The window by the bar: an empty place moves it, an edge resizes it, a double click fills the screen
    do {
        var at = NSPoint(x: 500, y: 500)
        bar.mouse = { at }
        bar.isUnderMenu = false
        bar.strip = Strip(groups: halvesOf, starts: [53, 500], shown: ["local_a", "local_b"], current: "local_b", isSplit: true, active: 1)
        func event(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: 400 - p.y), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        func take(_ p: CGPoint, by d: CGSize, clicks: Int = 1) -> String {
            hand.did = []; at = NSPoint(x: 500, y: 500)
            bar.mouseDown(with: event(.leftMouseDown, p, clicks))
            if d != .zero { for i in 1...4 { at = NSPoint(x: 500 + d.width * CGFloat(i) / 4, y: 500 - d.height * CGFloat(i) / 4); bar.mouseDragged(with: event(.leftMouseDragged, p)) } }
            bar.mouseUp(with: event(.leftMouseUp, p, clicks))
            return hand.did.joined(separator: ", ")
        }
        let gap = CGPoint(x: bar.place.rooms[0].maxX - 12, y: 18), over = CGPoint(x: 43, y: 18), tab = CGPoint(x: bar.place.tabs[0].frame.midX - 20, y: 18)
        check("the empty place between the tabs moves the window", bar.place.hit(gap) == nil && take(gap, by: CGSize(width: 90, height: 60)) == "grab move, let go", hand.did)
        check("the window stays under the very point that was taken", hand.taken == NSPoint(x: 500, y: 500), hand.taken)
        check("so does the place before the first tab", take(over, by: CGSize(width: -40, height: 0)) == "grab move, let go", hand.did)
        check("a click there that shakes moves nothing", take(over, by: CGSize(width: 2, height: 1)) == "pick -", hand.did)
        check("a click on the empty place above a half picks that half", take(gap, by: .zero) == "pick 0", hand.did)
        check("a double click fills the screen", take(gap, by: .zero, clicks: 2) == "fill", hand.did)
        check("the top edge resizes, also above a tab", take(CGPoint(x: 300, y: 1), by: CGSize(width: 0, height: 30)) == "grab top, let go" && take(CGPoint(x: tab.x, y: 2), by: CGSize(width: 0, height: 30)) == "grab top, let go", hand.did)
        check("a click on the very top of a tab still opens it", take(CGPoint(x: tab.x, y: 1), by: .zero) == "open local_a", hand.did)
        do {
            func move(_ p: CGPoint, _ time: Double) {
                bar.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: p.x, y: 400 - p.y), modifierFlags: [], timestamp: time, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
            }
            move(gap, 100); let first = bar.pointers
            for i in 1...300 { move(CGPoint(x: 60 + CGFloat(i), y: 18), 100 + Double(i) / 1000) }
            check("300 mouse moves over the bar set the pointer once", bar.pointers == first, bar.pointers - first)
            move(CGPoint(x: 300, y: 1), 100.31); let edge = bar.pointers; move(CGPoint(x: 300, y: 18), 100.32)
            check("the top edge changes it, and leaving the edge changes it back", edge == first + 1 && bar.pointers == first + 2, bar.pointers - first)
            move(CGPoint(x: 300, y: 18), 101)
            check("now and then it is set again", bar.pointers == first + 3, bar.pointers - first)
        }
        bar.isUnderMenu = true
        check("right under the menu bar the top of a tab is only a tab", take(CGPoint(x: tab.x, y: 1), by: .zero) == "open local_a" && take(CGPoint(x: gap.x, y: 1), by: CGSize(width: 0, height: 30)) == "grab move, let go", hand.did)
        bar.isUnderMenu = false
        // The second click of a pair lands where the first one has changed everything.
        func twice(_ p: CGPoint, _ first: @escaping () -> Void) -> [String] {
            hand.did = []
            bar.mouseDown(with: event(.leftMouseDown, p)); bar.mouseUp(with: event(.leftMouseUp, p))
            first()
            bar.mouseDown(with: event(.leftMouseDown, p, 2)); bar.mouseUp(with: event(.leftMouseUp, p, 2))
            return hand.did
        }
        let whole = bar.strip, last = bar.place.tabs.last!.frame, cross = CGPoint(x: last.maxX - 14, y: 18)
        let twoOnCross = twice(cross) { bar.strip.groups[1].removeLast() }
        check("× twice on the last tab closes it and leaves the window alone", twoOnCross.count == 1 && twoOnCross[0].hasPrefix("close"), twoOnCross)
        bar.strip = whole; bar.strip.active = 0
        let spot = CGPoint(x: 1000 - 12 - 15, y: 18)
        let twoOnFree = twice(spot) { bar.strip.active = 1 }
        check("a double click where the buttons come to stand presses none of them", twoOnFree == ["pick 1", "fill"], twoOnFree)
        do {
            func clear(_ p: CGPoint) -> Bool {
                let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!, k = CGFloat(rep.pixelsWide) / bar.bounds.width
                bar.cacheDisplay(in: bar.bounds, to: rep)
                return rep.colorAt(x: Int(p.x * k), y: Int(p.y * k))!.alphaComponent == 0
            }
            bar.strip = whole; bar.strip.hasOwn = true; bar.strip.active = 0
            let there = CGPoint(x: 945, y: 18)
            var isShut = false
            let two = twice(there) { bar.strip.active = 1; isShut = !clear(there) }
            check("nor does it reach the app's own buttons: they come when the hand is done", isShut && bar.place.gap?.contains(there) == true && two == ["pick 1", "fill"], (isShut, two))
            try? await Task.sleep(for: .milliseconds(Int(NSEvent.doubleClickInterval * 1000) + 60))
            check("and then they are there", bar.shut == nil && clear(there))
            bar.strip.active = 0
            let far = CGPoint(x: 700, y: 18)
            _ = twice(far) { bar.strip.active = 1 }
            check("a click elsewhere opens them at once", clear(there))
        }
        bar.strip = whole
        do {
            // What is really drawn, dot by dot: the bar must not stand out from the app's title row.
            func shot() -> NSBitmapImageRep {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = bar.bounds.size
                bar.cacheDisplay(in: bar.bounds, to: rep)
                return rep
            }
            func alpha(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Int { var p = [Int](repeating: 0, count: 4); rep.getPixel(&p, atX: x, y: y); return p[3] }
            func same(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int, _ other: (Int, Int)) -> Bool { var (p, q) = ([Int](repeating: 0, count: 4), [Int](repeating: 0, count: 4)); rep.getPixel(&p, atX: x, y: y); rep.getPixel(&q, atX: other.0, y: other.1); return zip(p, q).allSatisfy { abs($0 - $1) < 2 } }
            bar.strip.hasOwn = true
            for g in [0, 1] {
                bar.strip.active = g
                let rep = shot(), gap = bar.place.gap!
                let (from, to) = (Int(gap.minX * 2), Int(gap.maxX * 2))
                let isClear = stride(from: from, to: to, by: 5).allSatisfy { x in stride(from: 0, to: 72, by: 5).allSatisfy { alpha(rep, x, $0) == 0 } }
                let isFull = stride(from: 0, to: 2000, by: 5).filter { $0 < from || $0 >= to }.allSatisfy { x in stride(from: 0, to: 72, by: 5).allSatisfy { alpha(rep, x, $0) == 255 } }
                check("the opening over the app's buttons is clear, and only that (half \(g + 1))", isClear && isFull, (gap, isClear, isFull))
            }
            bar.strip.active = 1
            let rep = shot(), free = (Int(bar.place.rooms[1].maxX) * 2 - 8, 30)
            check("the bar draws no line of its own along its lower edge", stride(from: 6, to: Int(bar.place.gap!.minX * 2), by: 1).filter { x in !bar.place.rooms.contains { abs(CGFloat(x) / 2 - $0.minX) < 2 } && !bar.place.tabs.contains { abs(CGFloat(x) / 2 - $0.frame.maxX) < 2 } }.allSatisfy { same(rep, $0, 71, free) })
            let edge = Int(bar.place.rooms[1].minX * 2)
            check("the line between two halves stands where the app's own goes on, one point wide", !same(rep, edge, 60, free) && !same(rep, edge + 1, 60, free) && same(rep, edge - 1, 60, free) && same(rep, edge + 2, 60, free))
            bar.strip.starts = [53, 500.3]
            check("on whole dots of the screen", bar.place.rooms[1].minX == 500.5, bar.place.rooms[1].minX)
            // The pointer over them is the app's.
            let was = bar.pointers
            for i in 0..<40 { bar.mouseMoved(with: event(.mouseMoved, CGPoint(x: bar.place.gap!.minX + 3 + CGFloat(i), y: 18))) }
            check("over the app's buttons the bar leaves the pointer alone", bar.pointers == was, bar.pointers - was)
            bar.strip = whole
        }
        do {
            // Under a resting mouse the first click brings something else.
            let mark = FileID.of("/x/a.ts"), other = FileID.of("/x/b.ts")
            func file(_ id: String) -> Tab { var one = Tab(id: id, title: "a.ts", state: .idle); one.file = FileMark(name: "a.ts"); return one }
            let few = [Tab(id: "local_a", title: "A", state: .idle), Tab(id: "local_b", title: "B", state: .idle)]
            bar.strip = Strip(groups: [few], current: "local_a")
            let new = bar.place.actions.first { $0.action == .new }!.frame
            let square = bar.place.actions.first { $0.action == .beside }!.frame
            // A tab right over the place of the button.
            var wide = Strip(groups: [(0..<9).map { Tab(id: "local_\($0)", title: "O sesiune cu nume lung", state: .idle) }], starts: [0], current: "local_8", active: 0)
            wide.groups.append([]); wide.starts = [0, 999]; wide.active = 1; wide.isSplit = true
            bar.strip = wide
            let spot = CGPoint(x: new.midX, y: 18)
            let onTab = twice(spot) { bar.strip = Strip(groups: [few], current: "local_a") }
            check("a double click on a tab presses no button that comes under it", onTab.count == 1 && onTab[0].hasPrefix("open local_"), onTab)
            bar.strip = Strip(groups: [few], current: "local_a")
            let onSquare = twice(CGPoint(x: square.midX, y: 18)) { bar.strip = wide }
            check("a double click on the square closes no tab that comes under it", onSquare == ["toggle"], onSquare)
            bar.strip = Strip(groups: [[file(mark), file(other)]], current: other)
            let end = bar.place.tabs[0].frame
            let pinned = twice(CGPoint(x: end.minX + 40, y: 18)) { bar.strip = Strip(groups: [[file(other), file(mark)]], current: mark) }
            check("a double click on a file keeps that file, also when the row has moved", pinned == ["open \(mark)", "pin \(mark)"], pinned)
            let crosses = twice(CGPoint(x: bar.place.tabs[0].frame.maxX - 14, y: 18)) { bar.strip = Strip(groups: [[file(mark)]], current: mark) }
            check("× after × closes the next one", crosses == ["close \(other)", "close \(mark)"], crosses)
            bar.strip = Strip(groups: [few], current: "local_a")
            check("at the very top of a screen the buttons answer too", bar.place.actions.allSatisfy { one in bar.place.hit(CGPoint(x: one.frame.midX, y: 0)) == .action(one.action) })
            let (low, high) = (NSRect(x: 0, y: 0, width: 1728, height: 1117), NSRect(x: -200, y: 1117, width: 2560, height: 1440))
            check("only the screen with the title row says if the window is at its top", Seat.isAtTop(NSRect(x: 0, y: 0, width: 1728, height: 1117), of: [low, high]) && !Seat.isAtTop(NSRect(x: 100, y: 718, width: 1200, height: 800), of: [low, high])
                && !Seat.isAtTop(NSRect(x: 0, y: 0, width: 1728, height: 1084), of: [low, high]) && Seat.isAtTop(NSRect(x: 0, y: 1500, width: 900, height: 1057), of: [low, high]))
            bar.strip = whole
        }
        hand.did = []; at = NSPoint(x: 500, y: 500)
        bar.mouseDown(with: event(.leftMouseDown, gap)); at.x = 600; bar.mouseDragged(with: event(.leftMouseDragged, gap)); bar.mouseMoved(with: event(.mouseMoved, gap))
        check("a window whose end of the drag got lost is let go", hand.did == ["grab move", "let go"], hand.did)
        check("the buttons stand above the half where the person works", bar.place.actions.count == 5 && bar.place.actions.allSatisfy { $0.action == .files || $0.frame.minX > 500 })
        bar.strip.active = 0
        check("and go to the other half with the cursor", bar.place.actions.allSatisfy { $0.action == .files || $0.frame.minX > 53 && $0.frame.maxX < 500 } && bar.place.rooms[1].maxX == 1000 && bar.place.rooms[0].maxX <= bar.place.actions[0].frame.minX - Layout.grab)
        let thin = Layout(groups: halvesOf, starts: [0, 200], active: 0, size: CGSize(width: 1000, height: 36)) { _ in 60 }
        check("above a very narrow half only the button for a new session stays", thin.actions.map(\.action) == [.new] && thin.actions[0].frame.maxX < 200)
        let full = Layout(groups: [many], starts: [53], active: 0, size: wide) { _ in 200 }
        check("however many tabs there are, a free place stays", full.hit(CGPoint(x: full.actions[0].frame.minX - 12, y: 18)) == nil && full.hit(CGPoint(x: 30, y: 18)) == nil)

        let start = CGRect(x: 100, y: 200, width: 1200, height: 800)
        func pulled(_ pull: Pull, _ x: CGFloat, _ y: CGFloat) -> CGRect { pull.frame(from: start, by: CGSize(width: x, height: y), ceiling: 69) }
        check("the window goes with the mouse, and never under the menu bar", pulled(.move, 50, -30) == start.offsetBy(dx: 50, dy: -30) && pulled(.move, -3000, -900) == CGRect(x: -2900, y: 69, width: 1200, height: 800))
        check("the top edge moves only itself, and no window becomes too small to use", pulled(.top, 99, -500) == CGRect(x: 100, y: 69, width: 1200, height: 931) && pulled(.top, 0, 5000).height == Pull.least && pulled(.top, 0, 5000).maxY == 1000)
        let screen = CGRect(x: 0, y: 33, width: 1728, height: 1084)
        check("a full window taken sideways stays right under the menu bar", Pull.move.frame(from: screen, by: CGSize(width: 9, height: 0), ceiling: 33) == screen.offsetBy(dx: 9, dy: 0))
        check("a double click fills the screen, and another goes back", filled(start, screen: screen, before: nil) == screen && filled(screen, screen: screen, before: start) == start)
        check("with nothing to go back to, or a place that is gone, it becomes a window in the middle", filled(screen, screen: screen, before: nil).width < 1400 && screen.contains(filled(screen, screen: screen, before: CGRect(x: -9000, y: 100, width: 900, height: 700))))
        let upper = CGRect(x: -200, y: -1407, width: 2560, height: 1407)
        let across = CGRect(x: 100, y: -160, width: 1200, height: 800)
        check("let go on the screen above, the window goes there with most of itself", landed(across, mouse: CGPoint(x: 500, y: -140), screens: [screen, upper]) == CGRect(x: 100, y: -401, width: 1200, height: 800))
        let free = [screen, CGRect(x: -912, y: -1410, width: 2560, height: 1410)], entire = [CGRect(x: 0, y: 0, width: 1728, height: 1117), CGRect(x: -912, y: -1440, width: 2560, height: 1440)]
        check("also when it reaches past the side of that screen", stride(from: 100, to: 1600, by: 7).allSatisfy { x in
            let end = landed(CGRect(x: x, y: -200, width: 1351, height: 936), mouse: CGPoint(x: min(x + 400, 1640), y: -180), screens: free, whole: entire)
            let (a, b) = (end.intersection(entire[0]), end.intersection(entire[1]))
            return b.width * b.height > (a.isNull ? 0 : a.width * a.height) && end.minY >= -1410
        })
        check("else it stays where it was let go", landed(across.offsetBy(dx: 0, dy: 300), mouse: CGPoint(x: 500, y: 160), screens: [screen, upper]) == across.offsetBy(dx: 0, dy: 300) && landed(start, mouse: CGPoint(x: 9999, y: 9999), screens: [screen]) == start)
    }

    // The app's own way with the widths, letter by letter, against the bar's: many random pulls
    do {
        var dice: UInt64 = ProcessInfo.processInfo.environment["SEED"].flatMap(UInt64.init) ?? 7
        func roll(_ n: Int) -> Int { dice = dice &* 6364136223846793005 &+ 1442695040888963407; return Int(dice >> 33) % n }
        var wrong = ""
        for _ in 0..<400 where wrong.isEmpty {
            var weights: [Double]? = nil, count = 1 + roll(4), side = 253.0, isShut = roll(2) == 0, wide = 1200.0 + Double(roll(1400)), edges = Edges()
            edges.sidebar = 253; edges.fit(count)
            for _ in 0..<12 where wrong.isEmpty {
                let chat = wide - (isShut ? 53 : side)
                // U5: a column below 320 takes from the others.
                func shown() -> [Double] {
                    let e = weights?.count == count ? weights! : Array(repeating: 1, count: count), n = e.reduce(0, +), r = 320 / chat * n
                    guard e.contains(where: { $0 < r - 1e-6 }) else { return e }
                    let i = n - r * Double(e.count)
                    if i <= 0 { return e.map { _ in 1 } }
                    let a = e.map { max(0, $0 - r) }, o = a.reduce(0, +)
                    return a.map { r + i * $0 / o }
                }
                func lines() -> [Double] {
                    let e: [Double] = shown(), n: Double = e.reduce(0, +)
                    var at: Double = wide - chat, out: [Double] = []
                    for one in e { out.append(at); at += one / n * chat }
                    return out
                }
                let box = CGRect(x: 0, y: 69, width: wide, height: 900)
                switch roll(6) {
                case 0: isShut.toggle()
                case 1: wide = 1200 + Double(roll(1400))
                case 2:
                    let next = max(1, min(Int(chat / 360), count + (roll(2) == 0 ? 1 : -1)))
                    if next != count { count = next; weights = nil; edges.fit(count) }
                case 3 where !isShut:
                    let from = side + Double(roll(9)) - 4, to = from + Double(roll(300)) - 150
                    if edges.drag(.sidebar, from: from, to: to, window: box, isSidebarHidden: false) { side = min(420, side + to - from) }
                default:
                    guard count > 1 else { continue }
                    let t = roll(count - 1), e = shown(), sum = e.reduce(0, +), grab = Double(roll(12)) - 4.4, from = lines()[t + 1] + grab, move = Double(roll(900)) - 450
                    guard let line = edges.line(at: CGPoint(x: from, y: 500), window: box, columns: count, isSidebarHidden: isShut), line == .cut(t) else { wrong = "no line at \(from) of \(lines())"; continue }
                    let n = move * sum / chat, i = e[t] + e[t + 1], a = min(320 / chat * sum, i / 2), o = min(i - a, max(a, e[t] + n))
                    var s = e
                    if (o - e[t]) * n > 0 { s[t] = o; s[t + 1] = i - o }
                    weights = s
                    edges.drag(line, from: from, to: from + move, window: box, isSidebarHidden: isShut)
                }
                let now = wide - (isShut ? 53 : side), mine = halves(count, window: CGRect(x: 0, y: 69, width: wide, height: 900), bar: .zero, edges: edges, isSidebarHidden: isShut).map { Double($0.minX) }
                let e = { () -> [Double] in
                    let e = weights?.count == count ? weights! : Array(repeating: 1, count: count), n = e.reduce(0, +), r = 320 / now * n
                    guard e.contains(where: { $0 < r - 1e-6 }) else { return e }
                    let i = n - r * Double(e.count); if i <= 0 { return e.map { _ in 1 } }
                    let a = e.map { max(0, $0 - r) }, o = a.reduce(0, +); return a.map { r + i * $0 / o }
                }()
                let sum: Double = e.reduce(0, +)
                var at: Double = wide - now, theirs: [Double] = []
                for one in e { theirs.append(at); at += one / sum * now }
                if zip(mine, theirs).contains(where: { abs($0 - $1) > 0.6 }) { wrong = "bar \(mine) app \(theirs)" }
            }
        }
        check("the bar's lines stand where the app's do, after any pulls, sidebars, widths and halves", wrong.isEmpty, wrong)
    }

    // The app's own files
    do {
        func count(_ n: Int) -> [UInt8] { var n = n, out: [UInt8] = []; while n > 127 { out.append(UInt8(n & 127 | 128)); n >>= 7 }; return out + [UInt8(n)] }
        func little(_ n: UInt64, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: n >> (8 * UInt64($0))) } }
        func key(_ name: String) -> [UInt8] { Array("_https://claude.ai\u{0}\u{1}\(name)".utf8) }
        func panes(_ weights: String, _ more: String = "") -> [UInt8] { [1] + Array(#"{"state":{"colWeightsByMode":{\#(weights)},"rowSplit":0.5\#(more)},"version":4}"#.utf8) }
        func batch(_ at: UInt64, _ all: [([UInt8], [UInt8]?)]) -> [UInt8] {
            var out: [UInt8] = little(at, 8)
            out += little(UInt64(all.count), 4)
            for (k, v) in all {
                out.append(v == nil ? 0 : 1); out += count(k.count); out += k
                if let v { out += count(v.count); out += v }
            }
            return out
        }
        // Cut into pages, as the app does.
        func log(_ batches: [[UInt8]]) -> [UInt8] {
            var out: [UInt8] = []
            for one in batches {
                var rest = one[...], isFirst = true
                repeat {
                    if 32768 - out.count % 32768 < 7 { out += [UInt8](repeating: 0, count: 32768 - out.count % 32768) }
                    let part = rest.prefix(32768 - out.count % 32768 - 7); rest = rest.dropFirst(part.count)
                    out += [0, 0, 0, 0] + little(UInt64(part.count), 2) + [isFirst ? (rest.isEmpty ? 1 : 2) : (rest.isEmpty ? 4 : 3)] + part
                    isFirst = false
                } while !rest.isEmpty
            }
            return out
        }
        func block(_ all: [([UInt8], [UInt8])]) -> [UInt8] {
            var out: [UInt8] = []
            for (k, v) in all { out += count(0); out += count(k.count); out += count(v.count); out += k; out += v }
            out += little(0, 4); out += little(1, 4)
            return out
        }
        func packed(_ raw: [UInt8]) -> [UInt8] {
            var out = count(raw.count)
            for i in stride(from: 0, to: raw.count, by: 50) {
                let part = raw[i..<min(raw.count, i + 50)]
                out.append(UInt8((part.count - 1) << 2)); out += part
            }
            return out
        }
        func table(_ all: [([UInt8], UInt64, [UInt8])], isPacked: Bool) -> [UInt8] {
            let inside = block(all.map { ($0 + little($1 << 8 | 1, 8), $2) }), one = isPacked ? packed(inside) : inside
            let list = block([(Array("z".utf8) + little(0, 8), count(0) + count(one.count))]), at = one.count + 5
            var foot = count(0) + count(0) + count(at) + count(list.count)
            foot += [UInt8](repeating: 0, count: 48 - foot.count)
            return one + [isPacked ? 1 : 0, 0, 0, 0, 0] + list + [0, 0, 0, 0, 0] + foot
        }
        let box = FileManager.default.temporaryDirectory.appendingPathComponent("bara-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        func put(_ name: String, _ bytes: [UInt8]) { try! Data(bytes).write(to: box.appendingPathComponent(name)) }
        let store = LayoutStore(folder: box), P = "desktop-frame.paneStore.v1"
        let nothing = await store.look()
        put("000005.ldb", table([(key(P), 40, panes(#""code":[2,1]"#)), (key("dframe-store"), 41, [1] + Array(#"{"state":{"sidebarWidth":301.5}}"#.utf8))], isPacked: true))
        let fromTable = await store.look(), again = await store.look()
        check("the app's file of widths is read, once", nothing == nil && fromTable == Kept(weights: [2, 1], sidebar: 301.5, stamp: 41) && again == nil, fromTable as Any)
        let big = [UInt8](repeating: 65, count: 70_000)
        let text16 = [0] + Array(String(decoding: panes(#""code":[1,3]"#, #","x":"ț""#).dropFirst(), as: UTF8.self).data(using: .utf16LittleEndian)!)
        put("000006.log", log([batch(42, [(key("other"), big)]), batch(43, [(key(P), text16), (key("gone"), nil)])]))
        let fromLog = await store.look()
        check("what was written later counts, over many pages, in either kind of letters", fromLog == Kept(weights: [1, 3], sidebar: 301.5, stamp: 44), fromLog as Any)
        put("000006.log", log([batch(42, [(key("other"), big)]), batch(43, [(key(P), text16), (key("gone"), nil)]), batch(50, [(key(P), panes(""))])]) + [1, 2, 3, 4, 200, 0, 1, 9])
        let wide = await store.look()
        check("no widths there means equal halves; a line half written is left for later", wide?.weights == [] && wide?.stamp == 50, wide as Any)
        try! FileManager.default.removeItem(at: box.appendingPathComponent("000006.log"))
        let older = await store.look()
        check("files that tell an older story than the last time are not believed", older == nil)
        let good = [table([(key(P), 40, panes(#""code":[2,1]"#))], isPacked: true), table([(key(P), 40, panes(#""code":[2,1]"#))], isPacked: false), log([batch(43, [(key(P), text16)])])]
        var dice: UInt64 = 99
        func roll(_ n: Int) -> Int { dice = dice &* 6364136223846793005 &+ 1442695040888963407; return Int(dice >> 33) % n }
        for i in 0..<6000 {
            var bytes = good[i % 3]
            for _ in 0...roll(4) { bytes[roll(bytes.count)] = UInt8(roll(256)) }
            if roll(3) == 0 { bytes.removeLast(roll(bytes.count)) }
            if i % 3 == 2 { _ = LayoutStore.log(bytes) } else { _ = try? LayoutStore.table(bytes) }
        }
        check("6000 broken files do no harm", true)
        try? FileManager.default.removeItem(at: box)
        // Only where the Claude app has been opened.
        if FileManager.default.fileExists(atPath: LayoutStore.folder.path) {
            let live = await LayoutStore().look()
            check("the real file is read", live != nil && Edges.sidebars.contains(live!.sidebar ?? 288), live as Any)
        }
    }

    // MARK: long random days
    var seed = ProcessInfo.processInfo.environment["SEED"].flatMap(UInt64.init) ?? 20261227
    func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    var bad: [String] = [], acts = 0, gaveUp = 0
    for day in 0..<600 {
        let isHard = day % 3 == 0
        let w = await world([A], tabs: every) {
            $0.room = 2 + roll(3); $0.isMainFirst = roll(2) == 0; $0.opensLate = roll(3); $0.canPress = roll(2) == 0; $0.tardy = Double(roll(3)) * 0.1
            if isHard { $0.deafHosts = [every[roll(5)]]; $0.asleep = [every[roll(5)]] }
        }
        var trail = "", hasText = false, wishes = 0, start: [String] = []
        for _ in 0..<14 {
            acts += 1
            let tabs = w.director.tabs(), one = tabs.isEmpty ? N : tabs[roll(tabs.count)]
            if w.director.goal == nil, roll(8) == 0, w.claude.halves.count > 1 { w.claude.isExpanded = true; await w.director.look() }
            let deed = roll(12), count = w.director.groups.groups.count
            w.claude.clearSaid()
            var wished: Board?, sown: [String]?
            if w.director.goal == nil { (wishes, start) = (0, w.claude.screen.keys) }
            wishes += 1
            func drop(_ to: Drop) { w.director.drop(one, to); wished = w.director.goal }
            switch deed {
            case 0:
                w.director.openNew()
                wished = w.director.goal
            case 1: w.director.toggle(); wished = w.director.goal
            case 2: if one == N { hasText = false; w.claude.mainText = false }; w.director.close(one); wished = w.director.goal
            case 3: w.director.move(roll(2) == 0 ? .left : .right); wished = w.director.goal
            case 4: if w.director.goal == nil, let at = w.claude.halves.firstIndex(where: { $0.id == nil }) { w.claude.halves[at].id = "local_n\(day)x\(roll(100000))"; w.claude.halves[at].text = false; if at == 0 { hasText = false; w.claude.mainText = false } }
            case 5: if w.claude.halves[0].id == nil, w.director.goal == nil, w.director.draft?.isKept == true { w.claude.halves[0].text = true; w.claude.mainText = true; hasText = true }
            case 6 where w.director.goal == nil: w.claude.personActs(roll(6), every[roll(5)])
            case 7, 8: drop(.into(roll(max(1, count))))
            case 9, 10: drop(.beside(roll(max(1, count)), roll(2) == 0 ? .left : .right))
            default: w.director.open(one); wished = w.director.goal
            }
            // A new session on its way comes in the half with the cursor, in the place of what stood there.
            if let goal = wished, let seed = w.director.seed { sown = goal.shown.map { $0 == seed ? "new" : $0 }; wished = nil }
            trail += "\(deed):\(one.suffix(4)) "
            guard roll(4) > 0 else { continue }
            await w.done(); await w.director.look()
            let real = w.claude.screen
            if !w.claude.said.isEmpty || w.claude.takeAsked() {
                gaveUp += 1
                // What cannot be done takes nothing away.
                if wishes == 1, !isHard, deed != 6, let wished, !Set(start.filter { Session.isSafe($0) && wished.shown.contains($0) }).isSubset(of: real.keys), !w.claude.hasQuestion { bad.append("day \(day): \(w.short) and lost: \(start), window \(w.claude.picture) after \(trail) can \(w.claude.canPress) room \(w.claude.room) first \(w.claude.isMainFirst)\n\(w.claude.notes.suffix(22).joined(separator: "\n"))") }
            }
            else if let wished, !isHard, w.claude.canPress, !w.claude.isMainFirst, !wished.shown.contains(where: { Pane.isDraft($0) }), real.keys != wished.shown {
                bad.append("day \(day): wished \(wished.shown), window \(w.claude.picture) after \(trail)\n\(w.claude.notes.suffix(16).joined(separator: "\n"))")
            }
            else if let sown, !isHard, w.claude.canPress, !w.claude.isMainFirst, !w.claude.hasQuestion, real.keys.map({ Pane.isDraft($0) ? "new" : $0 }) != sown.map({ Pane.isDraft($0) ? "new" : $0 }) {
                bad.append("day \(day): sown \(sown), window \(w.claude.picture) after \(trail)")
            }
            if w.claude.askedInVain > 0 { bad.append("day \(day): asks for the permission it has, after \(trail)") }
            let now = w.director.tabs(), board = w.director.board
            if w.director.goal != nil { bad.append("day \(day): not done after \(trail)") }
            if w.director.screen != real || board.shown != real.all.flatMap({ $0.map(\.key) }) { bad.append("day \(day): shows \(board.shown), window \(w.claude.picture) after \(trail)") }
            if real.panes.contains(where: { !now.contains($0.key) }) || Set(now).count != now.count { bad.append("day \(day): tabs \(now), window \(w.claude.picture) after \(trail)") }
            if hasText, !now.contains(N) { bad.append("day \(day): text with no tab, window \(w.claude.picture) after \(trail)") }
            let doubles = board.groups.flatMap(\.tabs)
            if Set(doubles).count != doubles.count { bad.append("day \(day): a tab in two groups after \(trail)") }
            if bad.count > 4 { break }
        }
        if bad.count > 4 { break }
    }
    check("600 random days (SEED=n for others): the window becomes what was asked, each half has its tab, none twice, text keeps its tab, nothing hangs", bad.isEmpty, "\n     " + bad.prefix(4).joined(separator: "\n     "))
    print("     \(acts) actions, \(gaveUp) times the bar told why it could not")

    await keyTests { check($0, $1, $2) }
    await fileTests { check($0, $1, $2) }

    let start = Date()
    let reader = SessionReader()
    let real = reader.read()
    let mid = Date()
    _ = reader.read()
    print(String(format: "real files: %d sessions, first read %.0f ms, next %.1f ms", real.count, mid.timeIntervalSince(start) * 1000, Date().timeIntervalSince(mid) * 1000))
    check("a Mac where nobody has pulled the sidebar", usual == 288, usual)

    // Two accounts on one Mac: only the sessions of the one that is signed in
    let mac = FileManager.default.temporaryDirectory.appendingPathComponent("bara-\(UUID().uuidString)"), people = (0..<3).map { _ in UUID().uuidString.lowercased() }
    func keep(_ account: String, _ team: String, _ id: String) {
        let folder = mac.appendingPathComponent("list/\(account)/\(team)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! JSONSerialization.data(withJSONObject: ["sessionId": "local_\(id)", "title": id, "createdAt": 1, "lastFocusedAt": 1, "lastActivityAt": 1]).write(to: folder.appendingPathComponent("local_\(id).json"))
    }
    func signIn(_ words: [String: String]?, at time: Double) {
        let file = mac.appendingPathComponent("config.json")
        guard let words else { return try! FileManager.default.removeItem(at: file) }
        try! JSONSerialization.data(withJSONObject: words).write(to: file)
        try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: file.path)
    }
    keep(people[0], people[1], "one"); keep(people[0], people[2], "two"); keep(people[1], people[1], "three")
    let list = SessionReader(root: mac.appendingPathComponent("list"), config: mac.appendingPathComponent("config.json"))
    func titlesNow() -> [String] { list.read().map(\.title).sorted() }
    var saw = [titlesNow()]
    for (at, words) in [["lastKnownAccountUuid": people[0], "lastActiveOrgUuid": people[2]], ["lastKnownAccountUuid": people[1], "lastActiveOrgUuid": people[1]], ["lastKnownAccountUuid": people[0]], ["lastKnownAccountUuid": "../..", "lastActiveOrgUuid": ".."]].enumerated() {
        signIn(words, at: 1000 + Double(at)); saw.append(titlesNow())
    }
    check("only the sessions of the account that is signed in", saw == [["one", "three", "two"], ["two"], ["three"], ["one", "two"], ["one", "three", "two"]], saw)
    try? FileManager.default.removeItem(at: mac)

    // The menu in other languages: from an archive made here, and from the real app where there is one.
    func archive(_ files: [String: [String: String]]) -> Data {
        var body = Data(), list: [String: Any] = [:]
        for (name, words) in files {
            let data = try! JSONSerialization.data(withJSONObject: words)
            list[name] = ["size": data.count, "offset": "\(body.count)"]
            body += data
        }
        let head = try! JSONSerialization.data(withJSONObject: ["files": ["resources": ["files": ["i18n": ["files": list]]]]])
        func four(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
        let gap = (4 - head.count % 4) % 4
        return four(4) + four(8 + head.count + gap) + four(4 + head.count + gap) + four(head.count) + head + Data(count: gap) + body
    }
    let asar = FileManager.default.temporaryDirectory.appendingPathComponent("bara-\(UUID().uuidString).asar")
    try! archive(["en-US.json": ["1": "Close Split View", "2": "Back", "3": "Back", "4": "Something else"], "fr-FR.json": ["1": "Fermer la vue divisée", "2": "Retour", "3": "Précédent", "4": "Autre"], "de-DE.json": ["1": "Geteilte Ansicht schließen"]]).write(to: asar)
    let said = MenuWords.read(asar)
    check("the app's menu in other languages", said == ["Close Split View": ["Fermer la vue divisée", "Geteilte Ansicht schließen"], "Back": ["Retour", "Précédent"]], said)
    try! Data("no archive at all, only text".utf8).write(to: asar)
    check("a file that is no archive gives no words", MenuWords.read(asar).isEmpty && MenuWords.read(URL(fileURLWithPath: "/nowhere")).isEmpty, 0)
    try? FileManager.default.removeItem(at: asar)
    let app = URL(fileURLWithPath: "/Applications/Claude.app/Contents/Resources/app.asar")
    if FileManager.default.fileExists(atPath: app.path) {
        let begun = Date(), real = MenuWords.read(app)
        print(String(format: "     the real app: %d of %d menu words in other languages, in %.0f ms", real.count, ClaudeMenu.words.count, Date().timeIntervalSince(begun) * 1000), ClaudeMenu.words.subtracting(real.keys).sorted())
        check("the real app has its menu words where the bar looks for them", real["Close Split View"]?.isEmpty == false, real)
    }

    // Only where the Claude app keeps sessions.
    if FileManager.default.fileExists(atPath: SessionReader.root.path) { check("the real session list is read", !real.isEmpty) }
    await motionTests { check($0, $1, $2) }
    print("\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}

/// `Bara Sesiuni --picture out.png`: the bar as it draws itself, in each of its looks.
@MainActor func drawPicture(to path: String) -> Never {
    _ = NSApplication.shared
    let titles = ["Bara de sesiuni", "Magazin online", "Rețete", "Newsletter", "Plan de vacanță"]
    let list = titles.enumerated().map { Tab(id: "local_t\($0)", title: $1, state: .idle) }
    let current: String? = "local_t2"
    var mixed = list
    if mixed.count > 1 { mixed[0].state = .working; mixed[1].state = .unread }
    let many = (0..<18).map { Tab(id: "local_\($0)", title: ["Un titlu lung cât toată bara", "Joc de șah", "Test"][$0 % 3], state: [.idle, .working, .unread][$0 % 3]) }
    let other = mixed.first { $0.id != current }?.id ?? ""
    let born = Array(mixed.prefix(3)) + [Tab(id: Pane.mainDraft, title: Session.newTitle, state: .idle)] + mixed.dropFirst(3)
    let rows: [(Look, Bool, [Tab], String?, CGFloat)] = [(.dark, false, born, Pane.mainDraft, 1372), (.dark, true, mixed, current, 1400), (.dark, false, mixed, current, 1372), (.dark, false, mixed, other, 1372), (.dark, true, many, "local_12", 1400), (.light, true, mixed, current, 1400)]
    let height: CGFloat = 110
    let image = NSImage(size: NSSize(width: 1440, height: height * CGFloat(rows.count)), flipped: true) { rect in
        NSColor(white: 0.45, alpha: 1).setFill(); rect.fill()
        for (i, row) in rows.enumerated() {
            let top = CGFloat(i) * height + 14
            let size = NSSize(width: row.4, height: Seat.titleRow - 1)
            // The app's own window: its bright edge, its title row with the line under it, and in each half its three buttons.
            func half(_ x: CGFloat, _ end: CGFloat) {
                row.0.line.setFill()
                if x > 0 { NSRect(x: 20 + x, y: top, width: 1, height: 88).fill() }
                row.0.off.setStroke()
                for (k, shape) in [NSRect(x: -6, y: -5, width: 12, height: 12), NSRect(x: -7, y: -7, width: 14, height: 14), NSRect(x: -8, y: -7, width: 16, height: 14)].enumerated() {
                    NSBezierPath(roundedRect: shape.offsetBy(dx: 20 + end - 87 + CGFloat(k) * 32, dy: top + 22), xRadius: 3, yRadius: 3).stroke()
                }
            }
            row.0.active.setFill()
            NSRect(x: 20, y: top, width: 1400, height: 88).fill()
            NSColor(white: row.0 == .dark ? 1 : 0, alpha: 0.126).setFill()
            NSRect(x: 20, y: top + 44, width: 1400, height: 1).fill()
            NSColor(white: 1, alpha: 0.33).setFill()
            NSRect(x: 20, y: top, width: 1400, height: 1).fill()
            let view = BarView(frame: NSRect(origin: .zero, size: size))
            view.look = row.0; view.spin = 20
            view.strip = Strip(groups: [row.2], current: row.3, hasOwn: true)
            if i == 2 || i == 3 || i == 5 {
                let right = [other, "local_t4"]
                view.strip = Strip(groups: [row.2.filter { !right.contains($0.id) }, row.2.filter { right.contains($0.id) }], starts: [0, 640], shown: [current!, other], current: row.3, isSplit: true, active: row.3 == other ? 1 : 0, hasOwn: true)
            }
            if i == 4 {
                // Four halves beside a closed sidebar, the person in the second one, which is as narrow as the app allows.
                let shown = ["local_0", "local_5", "local_9", "local_13"]
                view.strip = Strip(groups: [Array(row.2[0..<5]), Array(row.2[5..<7]), Array(row.2[9..<11]), Array(row.2[13..<14])], starts: [43, 462, 782, 1090], shown: Set(shown), current: "local_5", isSplit: true, active: 1, hasOwn: true)
            }
            let starts = view.strip.starts
            for (g, x) in starts.enumerated() { half(g > 0 ? x : 0, g + 1 < starts.count ? starts[g + 1] : size.width + Seat.corner) }
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            view.cacheDisplay(in: view.bounds, to: rep)
            let shot = NSImage(size: size); shot.addRepresentation(rep)
            shot.draw(in: NSRect(x: 20, y: top + 1, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        return true
    }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2880, pixelsHigh: Int(image.size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = image.size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(origin: .zero, size: image.size))
    NSGraphicsContext.current?.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}
