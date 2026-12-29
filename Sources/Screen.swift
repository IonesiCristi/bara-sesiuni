import Foundation

/// One half of the window: a session, or an empty new session, which has no name of its own yet.
struct Pane: Equatable {
    var index = 0
    var col = 0
    var row = 0
    var kind = "session"
    var id: String?
    var isFocused = false

    /// The app calls the main half's new session a "page" and any other half's a "draft".
    var isDraft: Bool { id == nil && (kind == "page" || kind == "draft") }
    var key: String { id ?? (isDraft ? Pane.draft(index) : "other:\(index)") }

    init(index: Int = 0, col: Int = 0, row: Int = 0, kind: String = "session", id: String? = nil, isFocused: Bool = false) {
        (self.index, self.col, self.row, self.kind, self.id, self.isFocused) = (index, col, row, kind, id, isFocused)
    }

    /// The pane that a key stands for.
    init(key: String, col: Int, row: Int, isFocused: Bool) {
        let number = key.split(separator: ":").last.flatMap { Int($0) }
        let isSession = Session.isSafe(key)
        self.init(index: isSession ? 1 : number ?? 1, col: col, row: row, kind: isSession ? "session" : Pane.isDraft(key) ? (number == 0 ? "page" : "draft") : "other",
                  id: isSession ? key : nil, isFocused: isFocused)
    }

    /// The app keeps one new session for the main half; it is this one.
    static let mainDraft = draft(0)
    static func draft(_ index: Int) -> String { "draft:\(index)" }
    static func isDraft(_ key: String) -> Bool { key.hasPrefix("draft:") }
}

/// What the Claude window shows, as the app itself tells it.
struct Screen: Equatable {
    /// By column, then from top to bottom.
    var panes: [Pane] = []
    /// False on Chat, Cowork or another part of the app.
    var isCode = true
    /// The half that fills the window for now, with the others behind it.
    var expanded: Int?
    var setAside = 0
    var isSidebarHidden = false
    var isHidden = false
    /// When it was asked for: never part of what is compared.
    var askedAt = Date.distantPast
    /// Taken from the log, since no session answered: what stands beside it is not known.
    var isGuess = false

    static func == (a: Screen, b: Screen) -> Bool {
        a.panes == b.panes && a.isCode == b.isCode && a.expanded == b.expanded && a.setAside == b.setAside
            && a.isSidebarHidden == b.isSidebarHidden && a.isHidden == b.isHidden
    }

    init(panes: [Pane], askedAt: Date = .distantPast) {
        self.panes = panes.sorted { ($0.col, $0.row) < ($1.col, $1.row) }
        self.askedAt = askedAt
    }

    init?(answer: String, askedAt: Date = .distantPast) {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(answer.utf8))) as? [String: Any],
              let window = json["main_window"] as? [String: Any],
              let list = window["panes"] as? [[String: Any]], !list.isEmpty else { return nil }
        self.init(panes: list.map { one in
            Pane(index: one["index"] as? Int ?? 0, col: one["col"] as? Int ?? 0, row: one["row"] as? Int ?? 0,
                 kind: one["kind"] as? String ?? "page", id: (one["session_id"] as? String).flatMap { Session.isSafe($0) ? $0 : nil },
                 isFocused: one["focused"] as? Bool ?? false)
        }, askedAt: askedAt)
        isCode = (window["tab"] as? String ?? "code") == "code"
        expanded = window["expanded_pane"] as? Int
        setAside = window["set_aside_panes"] as? Int ?? 0
        isSidebarHidden = window["sidebar_collapsed"] as? Bool ?? false
        isHidden = window["hidden"] as? Bool ?? false
    }

    var isSplit: Bool { panes.count > 1 }
    var main: Pane? { panes.first { $0.index == 0 } }
    var focused: Pane? { panes.first(where: \.isFocused) ?? main }
    /// Where the person is; nil outside the Code part.
    var current: String? { isCode ? focused?.key : nil }
    /// From left to right, as the eye sees them: a half that fills the window is alone.
    var columns: [[Pane]] {
        if let expanded, let one = panes.first(where: { $0.index == expanded }) { return [[one]] }
        return all
    }
    func pane(_ key: String) -> Pane? { panes.first { $0.key == key } }
    /// Every column, also those behind a half that fills the window.
    var all: [[Pane]] { Array(Set(panes.map(\.col))).sorted().map { col in panes.filter { $0.col == col } } }
    /// The column of the main half.
    var mainColumn: Int { all.firstIndex { $0.contains { $0.index == 0 } } ?? 0 }
    func keys(at column: Int) -> String? { columns.indices.contains(column) ? columns[column].first?.key : nil }
    /// What stands on screen, from left to right.
    var keys: [String] { panes.map(\.key) }

    /// For the log: S a session, D a new one, O anything else; the main half is marked, the focused one too.
    var sketch: String {
        let parts = columns.map { $0.map { ($0.id != nil ? "S" : $0.isDraft ? "D" : "O") + ($0.index == 0 ? "*" : "") + ($0.isFocused ? "!" : "") }.joined(separator: "/") }
        return "[\(parts.joined(separator: " | "))]" + (isCode ? "" : " other part") + (expanded == nil ? "" : " expanded") + (setAside > 0 ? " aside \(setAside)" : "")
    }
}
