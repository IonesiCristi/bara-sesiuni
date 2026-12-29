import AppKit

/// The real Claude window: links, the helper in the sessions, the app's own menu.
@MainActor final class ClaudeWindow: Stage {
    private let helper = HelperLine()
    var isBusy: () -> Bool = { false } { didSet { helper.isBusy = isBusy } }
    let log = FocusLog()
    /// The session whose helper answered last.
    private var last: String?
    /// Sessions by when they were last on screen, newest first.
    var recent: () -> [Session] = { [] }
    /// The picture so far.
    var known: () -> Screen? = { nil }
    /// The person asked the bar for a new session, and it is still open.
    var isNewAsked: () -> Bool = { false }
    var tell: (String) -> Void = { _ in }
    var offerMenu: () -> Void = {}
    var offer: (@escaping () -> Void) -> Void = { _ in }
    /// The window's width beside the sidebar.
    var width: () -> CGFloat = { 0 }

    var process: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: claudeApp).first }

    func reset() { last = nil; helper.sweep(olderThan: 60) }

    private func cli(_ id: String) -> String { recent().first { $0.id == id }?.cli ?? "" }

    func layout() async -> Screen? {
        let at = Date()
        func read(_ answer: HelperLine.Answer) -> Screen? {
            guard case .done(let text) = answer, let found = Screen(answer: text, askedAt: at) else { return nil }
            let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            last = (json?["this_session"] as? [String: Any])?["session_id"] as? String ?? last
            return found
        }
        if let last {
            if let found = read(await helper.ask(.layout, host: last, cli: cli(last), patience: 0.8)) { return found }
            guard !Task.isCancelled else { return nil }
            self.last = nil
        }
        helper.sweep(olderThan: 60)
        if let found = read(await helper.ask(.layout, host: "*", cli: recent().first?.cli ?? "", patience: 1.2)) { return found }
        return Task.isCancelled ? nil : guess(at)
    }

    /// No session is awake: the app's log still says where the person is, though not what stands beside it.
    private func guess(_ at: Date) -> Screen? {
        guard let focus = log.last, focus.at > known()?.askedAt ?? .distantPast || known() == nil, known()?.isSplit != true else { return nil }
        var one = Screen(panes: [Pane(kind: focus.id == nil ? "page" : "session", id: focus.id, isFocused: true)], askedAt: at)
        one.isSidebarHidden = known()?.isSidebarHidden ?? false
        one.isGuess = true
        // No session can also mean another part of the app.
        one.isCode = focus.id != nil || isNewAsked()
        return one
    }

    func go(to id: String) {
        guard Session.isSafe(id) else { return }
        open("claude://claude.ai/epitaxy/\(id)")
    }

    func goNew() { open("claude://code/new") }

    private func open(_ link: String) {
        guard let url = URL(string: link) else { return }
        let begun = Date()
        NSWorkspace.shared.open(url)
        let took = Date().timeIntervalSince(begun) * 1000
        if took > 20 { note("a link took \(Int(took)) ms") }
    }

    func split(_ id: String, from host: String, isFresh: Bool, isWanted: @escaping () -> Bool) async -> HelperLine.Answer {
        await helper.ask(.split, host: host, cli: cli(host), id: id, patience: isFresh ? 12 : 4, isWanted: isWanted)
    }

    func closeOpened(_ id: String, by host: String, isFresh: Bool, isWanted: @escaping () -> Bool) async -> HelperLine.Answer {
        await helper.ask(.close, host: host, cli: cli(host), id: id, patience: isFresh ? 12 : 4, isWanted: isWanted)
    }

    var canPress: Bool { ClaudeMenu.isAllowed }
    var room: Int { min(5, max(1, Int(width() / Edges.narrowest))) }

    /// The app answers when it has time: what moves on the bar does not wait for it.
    func press(_ command: ClaudeMenu) async -> Bool {
        guard let process else { return false }
        // The command acts on the window in front.
        if !process.isActive { process.activate() }
        let isThere = await Task.detached(priority: .userInitiated) { command.press(in: process) }.value
        note("menu \(command) \(isThere)")
        return isThere
    }

    func pressNow(_ command: ClaudeMenu) -> Bool {
        guard let process else { return false }
        if !process.isActive { process.activate() }
        let isThere = command.press(in: process)
        note("menu \(command) \(isThere)")
        return isThere
    }

    var time: Double { ProcessInfo.processInfo.systemUptime }
    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    func say(_ note: String) { self.note("say: \(note)"); tell(note) }
    func offerBack(_ run: @escaping () -> Void) { note("offers the halves again"); offer(run) }
    var isHere: Bool { process?.isActive ?? false }
    func askForMenu() { note("needs the menu permission"); offerMenu() }

    /// What happened, without titles, for finding faults.
    func note(_ text: String) {
        let file = HelperLine.folder.appendingPathComponent("bar.log")
        let line = Data("\(Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current).year().month().day().time(includingFractionalSeconds: true))) \(text.replacingOccurrences(of: "local_", with: ""))\n".utf8)
        guard let end = try? FileHandle(forWritingTo: file) else { try? line.write(to: file); return }
        let size = (try? end.seekToEnd()) ?? 0
        try? end.write(contentsOf: line)
        try? end.close()
        if size > 300_000 {
            let old = HelperLine.folder.appendingPathComponent("bar.1.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: file, to: old)
        }
    }
}
