import Foundation

enum TabState { case idle, working, unread }

struct Session: Equatable {
    static let newTitle = "Sesiune nouă"

    var id: String
    var cli: String
    var title: String
    var isArchived: Bool
    var createdAt: Double
    /// When it last came on screen. A session started from a phone has none until then.
    var focusedAt: Double
    /// When its last turn began or ended.
    var turnAt: Double
    /// When the open turn began; 0 between turns.
    var workingSince: Double
    /// A quick side question under another session: the app never lists it.
    var isSideChat = false
    /// Not made by a timer or by another session.
    var isByPerson = true
    /// Where it works: the explorer shows this folder.
    var folder: String?

    init?(json: [String: Any]) {
        guard let id = json["sessionId"] as? String, Session.isSafe(id) else { return nil }
        func number(_ key: String) -> Double { (json[key] as? NSNumber)?.doubleValue ?? 0 }
        func isTrue(_ any: Any?) -> Bool { any as? Bool == true }
        self.id = id
        cli = json["cliSessionId"] as? String ?? ""
        folder = [json["cwd"], json["originCwd"]].compactMap { $0 as? String }.first { $0.hasPrefix("/") }
        let text = (json["title"] as? String ?? "")
            .components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        title = text.isEmpty ? Session.newTitle : text
        isArchived = isTrue(json["isArchived"])
        createdAt = number("createdAt")
        focusedAt = number("lastFocusedAt")
        turnAt = json["lastTurnEdgeAt"] == nil ? number("lastActivityAt") : number("lastTurnEdgeAt")
        workingSince = number("turnOpenAt")
        let parent = json["spawnedFrom"] as? [String: Any]
        isSideChat = isTrue(parent?["btw"]) && !isTrue(json["lineageDetached"])
        let remote = json["remoteControlSpawn"] as? [String: Any] ?? [:]
        isByPerson = (json["scheduledTaskId"] == nil || isTrue(json["scheduledRunContinued"]))
            && parent == nil && json["forkedFromSessionId"] == nil && json["importedFrom"] == nil && !isTrue(json["cronMade"])
            && !["createdByProgram", "rcChild", "projectThreadChild"].contains { isTrue(remote[$0]) }
    }

    init(id: String, title: String, createdAt: Double, focusedAt: Double, turnAt: Double = 0, workingSince: Double = 0, isArchived: Bool = false) {
        self.id = id; cli = id; self.title = title; self.isArchived = isArchived
        self.createdAt = createdAt; self.focusedAt = focusedAt; self.turnAt = turnAt; self.workingSince = workingSince
    }

    /// When the person opened it, as far as the files tell; 0 for never.
    var openedAt: Double { focusedAt > 0 ? focusedAt : isByPerson ? createdAt : 0 }

    /// The id goes into a link, so only the app's own form is taken.
    static func isSafe(_ id: String) -> Bool {
        id.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil
    }
}

/// What the tab of a file shows besides its name.
struct FileMark: Equatable {
    var name: String
    var isPreview = false
    var isDirty = false
    var isGone = false
}

struct Tab: Equatable {
    var id: String
    var title: String
    var state: TabState
    var file: FileMark?
}

/// What the person did to the tabs: kept between runs.
struct Memory: Codable, Equatable {
    /// Sessions last opened before this never became tabs.
    var since: Double = 0
    var closed: [String: Double] = [:]
    var order: [String] = []
    /// When each session was last seen on screen: what ended before that is no news.
    var seen: [String: Double]? = nil
    /// Which tab stands above which half.
    var board: Board? = nil
    var openers: [String: String]? = nil
    /// The open files, and the explorer.
    var desk: Desk? = nil
    var explorer: ExplorerMemory? = nil
}

/// The tab of a new session that has no name yet.
struct Draft: Equatable {
    /// The tab it opened from: it stands right after it.
    var after: String?
    var since: Double
    /// Where the person put its tab: right after this one, or first when empty. `after` stays the tab it goes back to.
    var stands: String?
    /// Opened from the bar: it stays when the person looks at another tab, as the app keeps its text.
    var isKept: Bool
}

/// Which sessions are tabs, in which order, and which one the person is in.
/// `asked` is what was just clicked: shown as current until the window says so.
/// `sprouts` are the new sessions of side halves, by key.
func strip(_ sessions: [Session], memory: Memory, screen: Screen?, draft: Draft?, sprouts: [String: Draft] = [:], asked: String? = nil, launchedAt: Double = 0, covered: Set<String> = []) -> (tabs: [Tab], current: String?) {
    let isThere = screen?.isCode == true
    let onScreen = isThere ? screen!.panes : []
    let shown = Set(onScreen.compactMap(\.id))
    let open = sessions.filter { one in
        !one.isArchived && !one.isSideChat && !(memory.closed[one.id].map { one.openedAt <= $0 } ?? false)
            && (one.openedAt > memory.since || shown.contains(one.id))
    }
    let place = Dictionary(memory.order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    let sorted = open.sorted { a, b in
        let (x, y) = (place[a.id] ?? Int.max, place[b.id] ?? Int.max)
        return x == y ? (a.createdAt, a.id) < (b.createdAt, b.id) : x < y
    }
    let newest = open.max { $0.focusedAt < $1.focusedAt }?.id
    var current = screen == nil ? newest : screen!.current
    var list = sorted.map { one in
        // On screen, but under a file: the person does not see it.
        let isSeen = (shown.contains(one.id) || one.id == current) && !covered.contains(one.id)
        let isNews = !isSeen && one.turnAt > max(covered.contains(one.id) ? 0 : one.openedAt, memory.seen?[one.id] ?? 0) + 2000
        return Tab(id: one.id, title: one.title, state: one.workingSince > launchedAt ? .working : isNews ? .unread : .idle)
    }
    // A session so new that its file is not written yet.
    let known = Set(sessions.map(\.id))
    for id in shown.subtracting(known).sorted() where memory.closed[id] == nil {
        list.insert(Tab(id: id, title: Session.newTitle, state: .working), at: place[id].map { at in list.firstIndex { (place[$0.id] ?? Int.max) > at } ?? list.count } ?? list.count)
    }
    for pane in onScreen where pane.index != 0 && pane.id == nil {
        let sprout = sprouts[pane.key], home = sprout?.stands ?? sprout?.after
        let at = home == "" ? 0 : home.flatMap { after in list.firstIndex { $0.id == after } }.map { $0 + 1 } ?? list.count
        list.insert(Tab(id: pane.key, title: pane.isDraft ? Session.newTitle : pane.kind == "artifact" ? "Artefact" : pane.kind == "project" ? "Proiect" : "Sesiune", state: .idle), at: at)
    }
    if draft != nil || onScreen.contains(where: { $0.key == Pane.mainDraft }) {
        let at = draft?.after == "" ? 0 : draft?.after.flatMap { after in list.firstIndex { $0.id == after } }.map { $0 + 1 } ?? list.count
        list.insert(Tab(id: Pane.mainDraft, title: Session.newTitle, state: .idle), at: at)
    }
    if let asked, list.contains(where: { $0.id == asked }) { current = asked }
    return (list, current)
}

/// The order of the tabs once the new session `draft` has become `id`: same place, no jump. When the window has
/// already lost the tab of the new session, that place is right after `home`, the tab it covered.
func order(_ tabs: [String], _ draft: String = Pane.mainDraft, after home: String? = nil, draftBecame id: String) -> [String] {
    var tabs = tabs.filter { $0 != id }
    if !tabs.contains(draft), home == "" { tabs.insert(id, at: 0) }
    else if !tabs.contains(draft), let home, let at = tabs.firstIndex(of: home) { tabs.insert(id, at: at + 1) }
    return tabs.map { $0 == draft ? id : $0 }.filter(Session.isSafe)
}

/// Whether `id` was born in the new session that has been open since `since`, and is not an older one opened over it.
func isBorn(_ id: String, since: Double, in sessions: [Session]) -> Bool {
    sessions.first { $0.id == id }.map { $0.createdAt > since - 2000 } ?? true
}

/// Reads the small files in which the Claude app keeps its session list. It never writes them.
final class SessionReader {
    static let app = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude")
    static let root = app.appendingPathComponent("claude-code-sessions")
    private let root: URL, config: URL
    private var seen: [String: (stamp: Date, session: Session?)] = [:]
    private var owner: (stamp: Date?, account: String, team: String) = (nil, "", "")

    init(root: URL = SessionReader.root, config: URL = SessionReader.app.appendingPathComponent("config.json")) { (self.root, self.config) = (root, config) }

    /// The folder of the account that is signed in. On a Mac with one more account, the other's sessions cannot be opened now.
    /// All of them only when the app does not say who that is.
    private func places() -> [URL] {
        let files = FileManager.default
        func inside(_ folder: URL) -> [URL] { (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        let stamp = (try? files.attributesOfItem(atPath: config.path))?[.modificationDate] as? Date
        if stamp != owner.stamp, let data = try? Data(contentsOf: config), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            func name(_ key: String) -> String { (json[key] as? String).flatMap { UUID(uuidString: $0) == nil ? nil : $0 } ?? "" }
            owner = (stamp, name("lastKnownAccountUuid"), name("lastActiveOrgUuid"))
        }
        let account = root.appendingPathComponent(owner.account), team = account.appendingPathComponent(owner.team)
        if !owner.account.isEmpty, !owner.team.isEmpty, files.fileExists(atPath: team.path) { return [team] }
        if !owner.account.isEmpty, files.fileExists(atPath: account.path) { return inside(account) }
        return inside(root).flatMap(inside)
    }

    func read() -> [Session] {
        let files = FileManager.default
        var found: Set<String> = []
        do {
            for place in places() {
                let list = (try? files.contentsOfDirectory(at: place, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                for file in list where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    let path = file.path
                    found.insert(path)
                    let stamp = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    if seen[path]?.stamp == stamp { continue }
                    // A file caught half written is left as it was and read at the next look.
                    guard let data = try? Data(contentsOf: file),
                          let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                    seen[path] = (stamp, Session(json: json))
                }
            }
        }
        seen = seen.filter { found.contains($0.key) }
        var one: [String: Session] = [:]
        for session in seen.values.compactMap(\.session) where session.focusedAt >= one[session.id]?.focusedAt ?? 0 { one[session.id] = session }
        return Array(one.values)
    }
}

final class MemoryStore {
    private let key = "memory"
    private(set) var value: Memory

    init() {
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(Memory.self, from: data) {
            value = saved
        } else {
            value = Memory(since: (Date().timeIntervalSince1970 - 86_400) * 1000)
            save()
        }
    }

    func change(_ edit: (inout Memory) -> Void) {
        edit(&value)
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
