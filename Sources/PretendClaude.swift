import Foundation

/// A pretend Claude window for the tests, with the rules read from the app's own code (2.1.358):
/// a link opens in the main half or moves the cursor to the half that shows the session; closing the main half
/// makes the first session beside it the main one; a new session with text is not thrown away without a question.
@MainActor final class PretendClaude: Stage {
    struct Half { var id: String?; var text = false; var col: Int; var row = 0; var by: String?; var was: String? }
    /// The first one is the main half.
    var halves: [Half]
    var cursor = 0
    var room = 4
    var canPress = true
    var isCode = true
    /// Sessions whose process is stopped: they answer nobody until they come on screen.
    var asleep: Set<String> = []
    /// No session at all can tell the layout.
    var isMute = false
    /// The question over the window; while it is there no command works.
    var hasQuestion = false
    /// What the person does with the question when it comes.
    var answersQuestion: Bool?
    var slowAnswer = 1
    /// How long each look takes, in real seconds, so that a click can come in the middle.
    var lookTakes = 0.0
    /// Looks until the window goes silent.
    var goSilentAfter = -1
    /// Sessions whose helper never answers.
    var deafHosts: Set<String> = []
    /// The app's other way: the main half always stands first.
    var isMainFirst = false
    var opensLate = 0
    /// Whether the app has a way back in a side half.
    var hasHistory = true
    /// Seconds a sleeping session needs to wake up, and when each is awake.
    var wakesIn = 0.0, awakeAt: [String: Double] = [:]
    /// Sessions that may arrange only themselves.
    var ownOnly: Set<String> = []
    /// A session came on screen: the app writes the time into its file.
    var cameOn: (String) -> Void = { _ in }
    /// Expand: the half with the cursor covers the others.
    var isExpanded = false
    var refusedIds: [String: String] = [:]
    /// Sessions that have only just started: so many of their calls fail before they know the app's tools.
    var early: [String: Int] = [:]
    private(set) var looks = 0, looksAtSplit = 0
    private func isEarly(_ host: String) -> Bool {
        guard let left = early[host], left > 0 else { return false }
        early[host] = left - 1
        return true
    }
    var lateCloses = 0
    private func isCovered(_ at: Int) -> Bool { isExpanded && halves.count > 1 && at != cursor }
    var isRefusing: String?
    private(set) var said: [String] = []
    private(set) var notes: [String] = []
    private(set) var askedForMenu = 0
    private(set) var presses: [ClaudeMenu] = []
    func clearPresses() { presses = [] }
    private(set) var links: [String] = []
    private var clock = 0.0
    private var late: [() -> Void] = []

    init(_ ids: [String?], cursor: Int = 0) {
        halves = ids.enumerated().map { Half(id: $1, col: $0) }
        self.cursor = cursor
    }

    /// From left to right: a session's letter, "new" for a new one, in capitals... with ! where the cursor is.
    var picture: String {
        halves.indices.sorted { (halves[$0].col, halves[$0].row) < (halves[$1].col, halves[$1].row) }
            .map { (halves[$0].id.map { String($0.dropFirst(6)) } ?? (halves[$0].text ? "text" : "new")) + ($0 == cursor ? "!" : "") }.joined(separator: " ")
    }

    var screen: Screen {
        var one = Screen(panes: halves.enumerated().map { i, half in
            Pane(index: i, col: half.col, row: half.row, kind: half.id != nil ? "session" : i == 0 ? (isCode ? "page" : "chat") : "draft", id: isCode ? half.id : nil, isFocused: i == cursor)
        }, askedAt: Date())
        one.isCode = isCode
        one.expanded = isExpanded && halves.count > 1 ? cursor : nil
        return one
    }

    func layout() async -> Screen? {
        looks += 1
        if lookTakes > 0 { do { try await Task.sleep(for: .seconds(lookTakes)) } catch { return nil } }
        await Task.yield()
        clock += goSilentAfter == 0 ? 2 : 0.1
        if goSilentAfter == 0 { return nil }
        if goSilentAfter > 0 { goSilentAfter -= 1 }
        let awake = halves.contains { $0.id.map { !asleep.contains($0) } ?? false }
        return isMute && !awake ? nil : screen
    }

    private func later(_ act: @escaping () -> Void) { if opensLate > 0 { late.append(act) } else { act() } }

    func go(to id: String) {
        links.append(id)
        later { [self] in
            isCode = true
            if let at = halves.firstIndex(where: { $0.id == id }) {
                if at > 0, isCovered(at) { (halves[0].id, halves[at].id) = (halves[at].id, halves[0].id); halves[at].by = nil; cursor = 0 } else { cursor = at }
            } else {
                halves[0] = Half(id: id, col: halves[0].col, row: halves[0].row)
                cursor = 0
                cameOn(id)
            }
            if asleep.remove(id) != nil { awakeAt[id] = clock + wakesIn }
        }
    }

    /// The main half's new session keeps its text in one place, whatever stands on screen.
    var mainText = false
    func goNew() {
        links.append("new")
        later { [self] in
            isCode = true
            halves[0] = Half(id: nil, text: mainText, col: halves[0].col, row: halves[0].row)
            // The cursor stays where it was: the app's own flaw.
        }
    }

    var time: Double { clock }

    func split(_ id: String, from host: String, isFresh: Bool, isWanted: @escaping () -> Bool) async -> HelperLine.Answer {
        if tardy > 0 { await pause(tardy); if !isWanted() { return .noHelper } }
        await Task.yield()
        guard !asleep.contains(host), !deafHosts.contains(host) else { return .noHelper }
        looksAtSplit = looks
        if isEarly(host) { return .refused("HooksError: bara-sesiuni: $.mcp.call: no connected MCP tool \"open_session_in\" on a server named \"ccd_window\"") }
        if ownOnly.contains(host) { return .refused("Refused: a session that runs on an SSH host can arrange only itself and the sessions it started") }
        if let isRefusing { return .refused(isRefusing) }
        guard halves.contains(where: { $0.id == host }) else { return .refused("Refused: this session isn't on screen right now (the user is looking at something else)") }
        if isCovered(halves.firstIndex { $0.id == host }!) { return .refused("Refused: this session isn't on screen right now (covered)") }
        if halves.contains(where: { $0.id == id }) { if isCovered(halves.firstIndex { $0.id == id }!) { isExpanded = false }; return .done("No change: already open") }
        if let why = refusedIds[id] { return .refused(why) }
        defer { if halves.contains(where: { $0.id == id }) { cameOn(id) } }
        guard let place = freePlace() else { return .refused("Refused: the window's split view is full; adding another pane") }
        halves.append(Half(id: id, col: place.0, row: place.1, by: host)); isExpanded = false
        asleep.remove(id)
        return .done("ok")
    }

    private func freePlace() -> (Int, Int)? {
        let cols = Set(halves.map(\.col)).count
        if cols < room { return (cols, 0) }
        return (0..<cols).first { col in halves.filter { $0.col == col }.count == 1 }.map { ($0, 1) }
    }

    /// Seconds a helper takes to look at a question.
    var tardy = 0.0
    /// Sessions with something unsaved: their half is not closed by another session.
    var unsaved: Set<String> = []
    func closeOpened(_ id: String, by host: String, isFresh: Bool, isWanted: @escaping () -> Bool) async -> HelperLine.Answer {
        if tardy > 0 { await pause(tardy); if !isWanted() { return .noHelper } }
        await Task.yield()
        if let at = awakeAt[host], at > clock {
            let left = at - clock, patience = isFresh ? 12.0 : 4
            await pause(min(left, patience))
            if left > patience { return .noHelper }
        }
        guard !asleep.contains(host), !deafHosts.contains(host) else { return .noHelper }
        guard halves.contains(where: { $0.id == host }) else { return .refused("Refused: this session isn't on screen right now") }
        if isCovered(halves.firstIndex { $0.id == host }!) { return .refused("Refused: this session isn't on screen right now (covered)") }
        if isEarly(host) { return .refused("HooksError: bara-sesiuni: $.mcp.call: no connected MCP tool \"close_split\" on a server named \"ccd_window\"") }
        if lateCloses > 0 { lateCloses -= 1; return .refused("Refused: the window picked the command up too late (after this tool had already given up), so it deliberately did nothing. It is safe to try once more.") }
        guard let at = halves.dropFirst().firstIndex(where: { $0.id == id }) else { return .done("No change: there is no open split pane that this session opened.") }
        guard halves[at].by == host else { return .refused("Refused: that pane wasn't opened by this session, so it was left alone.") }
        guard cursor != at else { return .refused("Refused: the user's cursor is in that pane right now, so it was left open.") }
        guard !unsaved.contains(id) else { return .refused("Refused: this would take the user's unsaved work (such as a file edit) off screen") }
        remove(at)
        return .done("Closed the split pane")
    }

    /// Seconds the app needs to find a command, and how many times it does not find it.
    var pressTakes = 0.0, lostPresses = 0
    /// The person does something while the app looks for the command.
    var duringPress: (() -> Void)?
    func press(_ command: ClaudeMenu) async -> Bool {
        if let act = duringPress { duringPress = nil; act() }
        if pressTakes > 0 { await pause(pressTakes) }
        if lostPresses > 0 { lostPresses -= 1; return false }
        return pressNow(command)
    }
    func pressNow(_ command: ClaudeMenu) -> Bool {
        presses.append(command)
        guard isCode else { return false }
        guard !hasQuestion else { return true }
        switch command {
        case .newRight:
            guard Set(halves.map(\.col)).count < room else { return false }
            halves.append(Half(id: nil, col: Set(halves.map(\.col)).count))
            cursor = halves.count - 1
        case .newHere:
            if cursor == 0 { goNew(); links.removeLast(); return true }
            guard let id = halves[cursor].id else { return true }
            if unsaved.contains(id) { hasQuestion = true; return true }
            // A step in the half's own history: whoever opened it may still close it.
            (halves[cursor].id, halves[cursor].text, halves[cursor].was) = (nil, false, hasHistory ? id : nil)
        case .back:
            guard let was = halves[cursor].was, !halves.contains(where: { $0.id == was }) else { return false }
            if halves[cursor].id == nil, halves[cursor].text { question(); return true }
            (halves[cursor].id, halves[cursor].text, halves[cursor].was) = (was, false, nil)
        case .showSidebar, .hideSidebar: break
        case .focusNext:
            guard halves.count > 1 else { return false }
            let walk = halves.indices.sorted { (halves[$0].col, halves[$0].row) < (halves[$1].col, halves[$1].row) }
            cursor = walk[(walk.firstIndex(of: cursor)! + 1) % walk.count]
        case .close:
            guard halves.count > 1 else { return false }
            if let id = halves[cursor].id, unsaved.contains(id) { hasQuestion = true } else { close() }
        case .moveLeft, .moveRight:
            let to = halves[cursor].col + (command == .moveLeft ? -1 : 1)
            guard let other = halves.firstIndex(where: { $0.col == to }) else { return false }
            if isMainFirst, to == 0 || cursor == 0, halves[cursor].id == nil || halves[other].id == nil { return false }
            (halves[cursor].col, halves[other].col) = (halves[other].col, halves[cursor].col)
            // A pane that was moved is nobody's any more.
            if cursor > 0 { halves[cursor].by = nil }
            if isMainFirst, let first = halves.firstIndex(where: { $0.col == 0 }), first != 0 {
                halves.swapAt(0, first)
                cursor = cursor == first ? 0 : cursor == 0 ? first : cursor
            }
        }
        return true
    }

    private func close() {
        if cursor > 0 {
            if halves[cursor].id == nil, halves[cursor].text { return question() }
            return remove(cursor)
        }
        if let next = halves.indices.dropFirst().filter({ halves[$0].id != nil }).min(by: { (halves[$0].col, halves[$0].row) < (halves[$1].col, halves[$1].row) }) {
            halves[0].id = halves[next].id
            halves[0].col = halves[next].col; halves[0].row = halves[next].row
            halves[0].text = false
            remove(next)
        } else if halves[0].id != nil {
            halves[0].id = nil
        } else {
            if halves.last!.text { cursor = halves.count - 1; return question() }
            remove(halves.count - 1)
        }
    }

    private func question() {
        hasQuestion = true
        if let answersQuestion {
            late.append { [self] in hasQuestion = false; if answersQuestion { remove(cursor) } }
            opensLate = Int(clock / 0.4) + slowAnswer
        }
    }

    private func remove(_ at: Int) {
        let col = halves[at].col
        halves.remove(at: at)
        if cursor == at { cursor = halves.indices.min { abs(halves[$0].col - col) < abs(halves[$1].col - col) } ?? 0 } else if cursor > at { cursor -= 1 }
        // Columns close up.
        let cols = Array(Set(halves.map(\.col))).sorted()
        for i in halves.indices { halves[i].col = cols.firstIndex(of: halves[i].col)! }
    }

    func pause(_ seconds: Double) async {
        clock += seconds
        if lookTakes > 0 { try? await Task.sleep(for: .seconds(lookTakes)) }
        await Task.yield()
        if !late.isEmpty, clock > Double(opensLate) * 0.4 { let now = late; late = []; now.forEach { $0() } }
    }

    func say(_ note: String) { said.append(note) }
    func clearSaid() { said = []; askedForMenu = 0 }
    func takeAsked() -> Bool { askedForMenu > 0 }

    /// What the person does in the app itself, past the bar.
    func personActs(_ deed: Int, _ id: String) {
        guard !hasQuestion else { return }
        switch deed {
        case 0: if let at = halves.firstIndex(where: { $0.id == id }) { cursor = at } else { halves[0].id = id; halves[0].text = false; cursor = 0 }
        case 1: if !halves.contains(where: { $0.id == id }), let place = freePlace(), place.1 == 0 { halves.append(Half(id: id, col: place.0)); cursor = halves.count - 1 }
        case 2: if halves.count > 1, !halves[cursor].text { close() }
        case 3: cursor = halves.count - 1
        // The first side half goes, wherever the cursor is: what stands after it is counted anew.
        case 5: if halves.count > 2, !halves[1].text { let was = cursor; cursor = 1; close(); cursor = was > 1 ? was - 1 : was }
        default: if halves.count == 2, halves.allSatisfy({ $0.id != nil }), !isMainFirst { (halves[0].col, halves[1].col) = (halves[1].col, halves[0].col); halves[1].by = nil }
        }
    }
    /// Asked for a permission that is there already.
    private(set) var askedInVain = 0
    func askForMenu() { askedForMenu += 1; if canPress { askedInVain += 1 } }
    var isHere = true
    private(set) var offered: (() -> Void)?
    func offerBack(_ run: @escaping () -> Void) { offered = run }
    func note(_ text: String) { notes.append(text) }
}
