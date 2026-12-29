import AppKit
import ServiceManagement

let claudeApp = "com.anthropic.claudefordesktop"

/// One look at the ordinary windows on screen, front to back.
struct Windows {
    struct One { var number: Int; var owner: pid_t; var frame: CGRect }
    var list: [One] = []
    static let none = Windows(list: [])

    init(list: [One]) { self.list = list }

    init() {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        list = raw.compactMap { one in
            guard one[kCGWindowLayer as String] as? Int == 0,
                  one[kCGWindowAlpha as String] as? Double ?? 1 > 0.05,
                  let number = one[kCGWindowNumber as String] as? Int,
                  let owner = one[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = one[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return One(number: number, owner: owner, frame: frame)
        }
    }

    /// The app's main window: the first one it made, never a dialog or a pop-out.
    func main(of owner: pid_t) -> One? {
        list.filter { $0.owner == owner && $0.frame.width > 640 && $0.frame.height > 420 }.min { $0.number < $1.number }
    }

    /// Whether a window still lives, on screen or not.
    static func isThere(_ number: Int, of owner: pid_t) -> Bool {
        let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.contains { $0[kCGWindowNumber as String] as? Int == number && $0[kCGWindowOwnerPID as String] as? pid_t == owner }
    }

    /// The window that a press at `p` goes to; the bar's own are not meant.
    func top(at p: CGPoint) -> One? { list.first { $0.owner != getpid() && $0.frame.contains(p) } }

    func place(of number: Int) -> Int? { list.firstIndex { $0.number == number } }

    /// Whether a window in front of `number` reaches into `frame`.
    func isCovered(_ frame: CGRect, above number: Int) -> Bool {
        list.prefix { $0.number != number }.contains { $0.owner != getpid() && $0.frame.intersects(frame) }
    }

    /// The front one of the bar's own panels that stand right above the window, `but` that one.
    func topOwn(above number: Int, but: Int) -> Int? {
        guard let at = place(of: number) else { return nil }
        return list[..<at].reversed().prefix { $0.owner == getpid() }.last { $0.number != but }?.number
    }

    /// Whether one of the bar's own panels stands above the window, with nothing of another app between them.
    func isRight(_ panel: Int, above number: Int) -> Bool {
        guard let a = place(of: panel), let b = place(of: number), a < b else { return false }
        return list[a..<b].allSatisfy { $0.owner == getpid() }
    }
}

final class Panel: NSPanel {
    init(view: NSView, isTouchable: Bool) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 36), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Never set to false: a panel that was told so takes the clicks also where nothing is drawn, on the app's own buttons.
        if !isTouchable { ignoresMouseEvents = true }
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true
        // It lives in the same desktop as the window, and slides away with it.
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor final class Bar: NSObject, NSApplicationDelegate, BarDelegate {
    private let view = BarView()
    private let curtain = Curtain()
    private let ghost = Ghost()
    /// While a tab is dragged the bar looks often: at the drop it knows the window, and the helper is awake.
    private var nextWarm = Date.distantPast
    private lazy var panel = Panel(view: view, isTouchable: true)
    private let reader = SessionReader()
    private let memory = MemoryStore()
    private let window = ClaudeWindow()
    /// The explorer and the open files.
    private let bench = Workbench()
    private var windows = Windows.none
    /// The sidebar was opened or closed from here, and the app has not told of it yet.
    private var sidebarWish: (isHidden: Bool, at: Date)?
    private var lastChatPress = Date.distantPast
    private var isAtLine = false
    private var lastJob = Date.distantPast
    private var nextDisk = Date.distantPast
    /// After every new build the Mac forgets what the person allowed: the bar says so by itself, once.
    private var hasAsked = false, askedAt = Date.distantPast, wasInFront = false
    /// The bar told the person that it needs the permission, and has not got it yet.
    private var isWaiting = false
    private var isAskingPermission = false
    private var permissionNote = 0
    private var nextPermission = Date.distantPast
    private lazy var keys = HotKey { [weak self] in self?.toggleExplorer() }
    private lazy var director = Director(stage: window)
    private var sessions: [Session] = []
    /// The Claude window's frame, its number and its run of the app.
    private var claude: CGRect?
    private var number: Int?
    private var run: (id: pid_t, at: Double)?
    private var seat: CGRect?
    private var edges = Edges()
    /// `isHidden`: whether the sidebar was closed when the mouse went down; the app may open it in the middle of the pull.
    private var grip: (line: Edges.Line, from: CGFloat, edges: Edges, isHidden: Bool)?
    private var lastTap: (line: Edges.Line, at: Date)?
    /// Tells of every press in other apps' windows, at the exact place.
    private var ears: Any?
    private var lateButton: Date?
    private var keptCuts: [CGFloat] = []
    private var notes = 0
    private var lastMove = Date.distantPast
    private var nextLook = Date.distantPast
    /// When the list of windows can be trusted again after the bar moved the window.
    private var restsAt = Date.distantPast
    private var nextRead = Date.distantPast
    private var nextLog = Date.distantPast
    private var nextSpin = Date.distantPast
    private var nextAsk = Date.distantPast
    private var isAsking = false
    private var lastFiles = ""
    /// Where the app itself keeps the widths, and whether what it wrote last is newer than what the bar saw.
    private var store = LayoutStore()
    private var nextStore = Date.distantPast
    private var isReading = false
    /// Read, but the window was not known yet.
    private var pending: Kept?
    private var trust: (isWaiting: Bool, mark: UInt64?) = (false, nil)
    /// Until then the bar does not know how many halves there are, and learning it changes no widths.
    private var hasSeenScreen = false
    /// The sidebar was pulled below its least width: the app closed it, or stopped it there.
    private var shortPull: Date?
    /// The window in the person's hand.
    private var carry: (pull: Pull, window: WindowHandle, start: CGRect, from: CGPoint, goal: CGRect)?
    private var beforeFill: CGRect?
    private var lastSeen: (ids: Set<String>, at: Date) = ([], .distantPast)
    private var wasPressed = false
    private var tries = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        view.delegate = self
        let width = UserDefaults.standard.double(forKey: "sidebar")
        if Edges.sidebars.contains(width) { edges.sidebar = width }
        edges.restore((UserDefaults.standard.array(forKey: "cuts") as? [Double] ?? []).map { CGFloat($0) })
        keptCuts = edges.cuts
        // Started again right after a drag: the app has not written it down yet.
        if Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "widthsChanged") < 90 { trust = (true, nil) }
        window.recent = { [weak self] in self?.sessions.filter { !$0.isArchived && !$0.cli.isEmpty }.sorted { $0.focusedAt > $1.focusedAt } ?? [] }
        window.known = { [weak self] in self?.director.screen }
        window.isBusy = { [weak self] in self.map { $0.director.job != nil || $0.view.isDragging } ?? false }
        view.slides = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        curtain.gone = { [weak self] in self?.show() }
        window.isNewAsked = { [weak self] in self?.director.draft?.isKept == true }
        window.tell = { [weak self] in self?.say($0) }
        window.offerMenu = { [weak self] in self?.sayPermission("Pentru asta, macOS cere voia ta: apasă aici", for: 12) }
        window.offer = { [weak self] run in self?.say("Pune jumătățile la loc: apasă aici", for: 20) { [weak self] in self?.view.note = nil; self?.view.onNote = nil; run() } }
        window.width = { [weak self] in self.flatMap { bar in bar.claude.map { $0.width - bar.edges.side(isHidden: bar.isSidebarHidden) } } ?? 0 }
        director.tabs = { [weak self] in self?.view.tabs.map(\.id).filter { !FileID.isFile($0) } ?? [] }
        director.sessions = { [weak self] in self?.sessions ?? [] }
        director.reorder = { [weak self] ids in self?.memory.change { $0.order = ids } }
        director.forget = { [weak self] ids in
            let now = Date().timeIntervalSince1970 * 1000
            self?.memory.change { for id in ids { $0.closed[id] = now } }
        }
        director.restored = { [weak self] in self?.bench.halvesCome() }
        director.renamed = { [weak self] in self?.bench.rename(session: $0, to: $1) }
        director.changed = { [weak self] in self?.changed() }
        director.restore(memory.value.board, openers: memory.value.openers)
        director.save = { [weak self] in
            guard let self, memory.value.board != director.board || memory.value.openers != director.openers else { return }
            memory.change { ($0.board, $0.openers) = (self.director.board, self.director.openers) }
        }
        bench.changed = { [weak self] in self?.show() }
        bench.save = { [weak self] in
            guard let self, memory.value.desk != bench.desk || memory.value.explorer != bench.state else { return }
            memory.change { ($0.desk, $0.explorer) = (self.bench.desk, self.bench.state) }
        }
        bench.say = { [weak self] in self?.say($0) }
        bench.isInFront = { [weak self] in self?.isInFront ?? false }
        bench.activate = { [weak self] in self?.window.process?.activate() }
        bench.forward = { [weak self] in self?.forward($0) }
        bench.openNew = { [weak self] in self?.openNew() }
        bench.toggleExplorer = { [weak self] in self?.toggleExplorer() }
        bench.bringUp = { [weak self] in self?.show(file: $0) }
        bench.goTo = { [weak self] in self?.director.pick($0) }
        bench.splitOff = { [weak self] in self?.splitOff($0, $1, $2) }
        bench.restore(memory.value.desk, memory.value.explorer)
        view.registerForDraggedTypes([.fileURL])
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appCame), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(lookNow), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(lookNow), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        ears = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.button(event.type == .leftMouseDown, at: event.cgEvent?.location) }
        }
        keys.isOn = isInFront
        window.note("bar starts")
    }

    func applicationWillTerminate(_ note: Notification) { bench.keepAll() }

    @objc private func appCame(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let isClaude = app?.bundleIdentifier == claudeApp
        keys.isOn = isClaude
        if !isClaude { bench.wentToBack() }
        // A click into a chat says itself where the keyboard goes.
        if isClaude, Date().timeIntervalSince(lastChatPress) > 0.6 { isMainInFront ? bench.cameToFront() : bench.cameElsewhere() }
    }

    /// Of the app's own windows, the one with the bar stands in front.
    private var isMainInFront: Bool {
        guard let id = window.process?.processIdentifier, let number else { return true }
        return (Windows().list.first { $0.owner == id && $0.frame.height > 100 }?.number ?? number) == number
    }

    @objc private func lookNow() {
        (lastMove, nextLook, nextRead, tries) = (Date(), .distantPast, .distantPast, 0)
        askSoon(0.3)
    }

    private var isSidebarHidden: Bool {
        if let wish = sidebarWish, Date().timeIntervalSince(wish.at) < 4, director.screen?.askedAt ?? .distantPast < wish.at.addingTimeInterval(0.5) { return wish.isHidden }
        return director.screen?.isSidebarHidden ?? false
    }
    private var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeApp }

    private func tick() {
        let now = Date()
        let isPressed = NSEvent.pressedMouseButtons & 1 != 0
        if isPressed == wasPressed { lateButton = nil; if isPressed { dragLine() } }
        // The event itself is on its way, and knows the place better. It does not come for the bar's own windows.
        else if let at = lateButton { if now.timeIntervalSince(at) > 0.08 { button(isPressed, at: nil) } }
        else { lateButton = now }
        // The end of a drag can get lost, in a menu or while the bar is put away: nobody holds the window any more.
        if carry != nil, !isPressed, !wasPressed { letGoOfWindow() }
        if now >= nextLook { follow(now) }
        guard claude != nil else { return }
        if now >= nextLog {
            nextLog = now.addingTimeInterval(0.15)
            if director.job != nil { lastJob = now }
            if let focus = window.log.look() {
                director.hint(focus.id)
                bench.heard(focus.id, isOwn: director.goal != nil || now.timeIntervalSince(lastJob) < 2)
                askSoon(0.05)
            }
        }
        if now >= nextRead {
            nextRead = now.addingTimeInterval(0.7)
            sessions = reader.read()
            let files = sessions.filter { !$0.isArchived }.map(\.id).sorted().joined() + "\(sessions.map(\.focusedAt).max() ?? 0)"
            if files != lastFiles { lastFiles = files; askSoon(0.1) }
            director.tick()
            show()
        }
        if now >= nextStore, !isReading { readStore() }
        // Not while another note waits for a click.
        if isInFront != wasInFront {
            wasInFront.toggle()
            // The person is back, and the permission may still be missing.
            if wasInFront, now.timeIntervalSince(askedAt) > 180 { hasAsked = false }
        }
        if !hasAsked, view.onNote == nil, isInFront, director.screen != nil {
            (hasAsked, askedAt) = (true, now)
            if !ClaudeMenu.isAllowed { window.note("not allowed yet"); sayPermission("Bara e nouă, macOS cere voia ta: apasă aici", for: 180) }
        }
        if now >= nextPermission { nextPermission = now.addingTimeInterval(0.5); lookAtPermission() }
        if now >= nextDisk { nextDisk = now.addingTimeInterval(0.8); bench.checkDisk() }
        if now >= nextAsk, !isAsking, director.job == nil { ask() }
        if now >= nextSpin, view.tabs.contains(where: { $0.state == .working }), panel.occlusionState.contains(.visible),
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            nextSpin = now.addingTimeInterval(1.0 / 15)
            view.spin += 6
        }
    }

    private func button(_ isDown: Bool, at p: CGPoint?) {
        lateButton = nil
        wasPressed = isDown
        // No event came from outside: the press is in one of the bar's own panels, which tell of it themselves.
        if isDown, p == nil { nextLook = .distantPast; return }
        isDown ? pressed(at: p ?? mouse) : released(at: p ?? mouse)
    }

    private func pressed(at p: CGPoint) {
        nextLook = .distantPast
        if let claude, let number, claude.contains(p), !windows.isCovered(CGRect(x: p.x, y: p.y, width: 1, height: 1), above: number) {
            lastChatPress = Date()
            // A line or an edge that is only pulled takes nobody out of their file.
            isAtLine = !claude.insetBy(dx: 9, dy: 9).contains(p) || edges.line(at: p, window: claude, columns: director.screen?.columns.count ?? 1, isSidebarHidden: isSidebarHidden) != nil
            if isAtLine { bench.linePressed() }
            if !isAtLine, !bench.isCovered(p) { bench.explorer.leaveName(); bench.leave() }
        } else if let there = windows.top(at: p), there.number != number, there.owner == window.process?.processIdentifier { bench.cameElsewhere() }
        guard let claude, isInFront else { return }
        grip = edges.line(at: p, window: claude, columns: director.screen?.columns.count ?? 1, isSidebarHidden: isSidebarHidden).map { ($0, p.x, edges, isSidebarHidden) }
    }

    /// The tabs go along while the person pulls a line.
    private func dragLine() {
        guard let grip, let claude, abs(mouse.x - grip.from) > 3 else { return }
        var next = grip.edges
        next.drag(grip.line, from: grip.from, to: mouse.x, window: claude, isSidebarHidden: grip.isHidden)
        if grip.line == .sidebar { askSoon(0.3) }
        if next != edges { edges = next; show() }
    }

    /// The bar knows something that the app has yet to write down.
    private func distrust() {
        trust = (true, nil)
        // Read before the change: it says nothing about it.
        pending = nil
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "widthsChanged")
    }

    private func readStore() {
        nextStore = Date().addingTimeInterval(1)
        isReading = true
        let from = store
        Task {
            let kept = await from.look()
            isReading = false
            if let kept, from === store { heed(kept) }
        }
    }

    /// Puts right what the bar missed: a line moved with the keyboard, while the bar was off, or by a rule it does not know.
    private func heed(_ kept: Kept) {
        pending = kept
        guard grip == nil, director.job == nil, let screen = director.screen, screen.isCode, !screen.isGuess else { return }
        pending = nil
        if trust.isWaiting {
            guard let mark = trust.mark else { trust.mark = kept.stamp; return }
            guard kept.stamp > mark else { return }
            trust = (false, nil)
        }
        var next = edges
        next.heed(kept, columns: screen.all.count)
        guard next != edges else { return }
        window.note("widths from the app: \(next.cuts.map { ($0 * 1000).rounded() / 1000 }) sidebar \(next.sidebar)")
        edges = next
        keepCuts()
        UserDefaults.standard.set(edges.sidebar, forKey: "sidebar")
        nextLook = .distantPast
        show()
    }

    /// Any click in the window can open, close or move something.
    private func released(at p: CGPoint) {
        if isInFront { askSoon(0.4) }
        if isAtLine { isAtLine = false; bench.lineReleased() }
        guard let grip, let claude else { return }
        self.grip = nil
        let x = p.x
        edges = grip.edges
        if abs(x - grip.from) > 3 {
            if !edges.drag(grip.line, from: grip.from, to: x, window: claude, isSidebarHidden: grip.isHidden) { shortPull = Date() }
        } else if case .cut = grip.line {
            // A double click makes the halves equal.
            guard let tap = lastTap, tap.line == grip.line, Date().timeIntervalSince(tap.at) < NSEvent.doubleClickInterval else { return lastTap = (grip.line, Date()) }
            lastTap = nil
            edges.even()
        } else {
            return
        }
        distrust()
        keepCuts()
        if grip.line == .sidebar { UserDefaults.standard.set(edges.sidebar, forKey: "sidebar") }
        nextLook = .distantPast
        show()
    }

    /// From the top-left of the main screen, as the window list counts.
    private var mouse: CGPoint { CGPoint(x: NSEvent.mouseLocation.x, y: mainTop - NSEvent.mouseLocation.y) }
    private var mainTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    // MARK: On the window

    /// Keeps the bar on the Claude window, wherever the window goes and whatever is in front of it.
    private func follow(_ now: Date) {
        guard let app = window.process, !NSScreen.screens.isEmpty else { return hide(now) }
        if run?.id != app.processIdentifier {
            // Another run of the app: what was on screen, and who could tell, is gone.
            if run != nil {
                window.note("another run of Claude")
                hasAsked = false
                bench.halvesMayGo()
                director.reset()
                // It takes its widths from this very store, which may have been made anew.
                (store, trust, pending, hasSeenScreen, nextStore) = (LayoutStore(), (false, nil), nil, false, .distantPast)
            }
            window.reset()
            run = (app.processIdentifier, (app.launchDate?.timeIntervalSince1970 ?? 0) * 1000)
            number = nil
        }
        let windows = Windows()
        self.windows = windows
        if let number, !windows.list.contains(where: { $0.number == number }), !Windows.isThere(number, of: app.processIdentifier) { self.number = nil }
        // An earlier window than the one the bar holds: that one was a pop-out.
        if let best = windows.main(of: app.processIdentifier), best.number < number ?? .max { number = best.number }
        guard let one = windows.list.first(where: { $0.number == number }) else { return hide(now) }
        // In the person's hand: the bar goes with the mouse, and this look would only pull it back.
        // The list of windows is a little late too: right after, it still tells the place before.
        if carry != nil || now < restsAt {
            // Back on screen while it is held.
            if claude == nil { claude = one.frame }
            // Only the place is late, not the order: raising the window can put it over a bar that stood right above it.
            if let seat, !panel.isVisible || panel.isOnActiveSpace { stack(panel, seat, above: one.number) }
            return nextLook = now.addingTimeInterval(0.03)
        }
        if one.frame != claude { lastMove = now; curtain.end() }
        // The small window where the person was is closed: they are back here.
        if bench.isAway, isInFront, !windows.list.contains(where: { $0.owner == one.owner && $0.number != one.number && $0.frame.height > 100 }) { bench.cameToFront() }
        claude = one.frame
        // Fast while the window moves, slow while it rests.
        nextLook = now.addingTimeInterval(now.timeIntervalSince(lastMove) < 1 || NSEvent.pressedMouseButtons != 0 ? 0 : 0.2)

        let next = seat(on: one.frame)
        view.isUnderMenu = one.frame.minY - screenTop(for: one.frame) < 2
        let goal = cocoa(next)
        // The panel's own place is what counts: a display that comes or goes can move it.
        if next != seat || !panel.isVisible { tries = 0 }
        let isOff = abs(panel.frame.minX - goal.minX) > 1 || abs(panel.frame.minY - goal.minY) > 1 || abs(panel.frame.width - goal.width) > 1
        if next != seat || !panel.isVisible || isOff && tries < 5 {
            tries += 1
            seat = next
            panel.setFrame(goal, display: true)
            show()
        }
        // While nothing covers the window there, the bar floats: a click that raises the window cannot blink it away.
        // Else it stands right above the window, so that what covers the window covers the bar too.
        stack(panel, next, above: one.number)
        if curtain.panel.isVisible { stackCurtain() }
        placeCovers()
    }

    private func stack(_ panel: NSPanel, _ frame: CGRect, above number: Int) {
        // The light and the cards lie over the files: then the same must count for both.
        let isUnder = panel !== self.panel && curtain.panel.isVisible && frame.intersects(curtain.area)
        let isFree = !windows.isCovered(isUnder ? curtain.area : frame, above: number), top = isUnder && curtain.panel.level == .floating ? curtain.panel : self.panel
        let level: NSWindow.Level = isFree ? .floating : .normal
        if panel.level != level {
            panel.level = level
            // On a new level it stands before all others there: back behind the bar and the light.
            if isFree, panel !== self.panel, self.panel.isVisible, self.panel.level == .floating { panel.order(.below, relativeTo: top.windowNumber) }
        }
        if !panel.isVisible || !panel.isOnActiveSpace {
            panel.orderOut(nil)
            if !isFree { panel.order(.above, relativeTo: number) }
            // The bar, and the light under a dragged tab, stay above the files.
            else if panel !== self.panel, self.panel.isVisible, self.panel.level == .floating { panel.orderFrontRegardless(); panel.order(.below, relativeTo: top.windowNumber) }
            else { panel.orderFrontRegardless() }
        } else if !isFree, !windows.isRight(panel.windowNumber, above: number) {
            panel.order(.above, relativeTo: number)
        }
    }

    /// The explorer over the app's list of sessions, and the open files over their halves.
    private func placeCovers() {
        guard let claude, let number, seat != nil, director.screen != nil, !director.isLoose, let screen = director.picture, screen.isCode else { return bench.hideAll() }
        let columns = areas(screen.columns.count), board = director.groups
        // The lines between the halves, and the edges of the window, stay free for the mouse.
        let halves = columns.indices.compactMap { c -> (slot: Int, frame: CGRect)? in
            guard let key = screen.keys(at: c), columns[c].width > 120 else { return nil }
            let one = columns[c], left: CGFloat = c > 0 ? 8 : 5, right: CGFloat = c + 1 < columns.count ? 5 : 4
            return (board.group(of: key), CGRect(x: one.minX + left, y: one.minY + 1, width: one.width - left - right, height: one.height - 5))
        }
        let top = claude.minY + Seat.titleRow
        let side = isSidebarHidden ? nil : CGRect(x: claude.minX + 4, y: top, width: edges.sidebar - 9, height: claude.maxY - 4 - top)
        bench.place(halves, sidebar: side, look: view.look, cocoa: cocoa) { [weak self] in self?.stack($0, $1, above: number) }
    }

    private func hide(_ now: Date) {
        nextLook = now.addingTimeInterval(0.3)
        claude = nil
        // On another desktop it stays with its window.
        if panel.isVisible && panel.isOnActiveSpace { panel.orderOut(nil) }
        bench.hideAll()
        curtain.end()
        ghost.drop()
    }

    /// The top of the screen the window is on, below the menu bar.
    private func seat(on window: CGRect) -> CGRect {
        let there = cocoa(window)
        return Seat.of(window: window, sidebar: edges.sidebar, isSidebarHidden: isSidebarHidden, isAtTop: Seat.isAtTop(there, of: NSScreen.screens.map(\.frame)))
    }

    private func screenTop(for window: CGRect) -> CGFloat {
        let rect = cocoa(window)
        let screen = NSScreen.screens.max { area($0.frame.intersection(rect)) < area($1.frame.intersection(rect)) }
        return mainTop - (screen?.visibleFrame.maxY ?? 0)
    }

    private func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    /// The window list counts from the top of the main screen, AppKit from its bottom.
    private func cocoa(_ rect: CGRect) -> NSRect {
        NSRect(x: rect.minX, y: mainTop - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The app keeps the widths of the halves, so the bar does too.
    private func keepCuts() {
        guard edges.cuts != keptCuts, edges.cuts.count > 0 else { return }
        keptCuts = edges.cuts
        UserDefaults.standard.set(edges.cuts.map { Double($0) }, forKey: "cuts")
    }

    /// The picture of the window, or what waits to be done in it, is another one.
    private func changed() {
        if let screen = director.screen, screen.isCode, !screen.isGuess {
            let was = edges
            edges.fit(screen.all.count)
            if let at = shortPull, screen.askedAt > at.addingTimeInterval(0.3) {
                shortPull = nil
                if !screen.isSidebarHidden { edges.sidebar = Edges.sidebars.lowerBound; distrust() }
            }
            if edges.cuts != was.cuts { if hasSeenScreen { distrust() }; grip = nil }
            hasSeenScreen = true
            keepCuts()
            if let pending { heed(pending) }
        }
        if let screen = director.screen, screen.isCode, director.goal == nil {
            // Closed on the bar, then opened again in the app, or never left the screen.
            let back = screen.panes.compactMap(\.id).filter { (memory.value.closed[$0] ?? .infinity) < screen.askedAt.timeIntervalSince1970 * 1000 }
            if !back.isEmpty { memory.change { for id in back { $0.closed[id] = nil } } }
        }
        // The halves are there, or will not come.
        if let wished = curtain.wished, director.screen?.keys == wished || director.goal == nil || director.goal!.shown != wished && !director.isBent { curtain.lift() }
        show()
    }

    private func show() {
        noteSeen()
        let screen = director.picture
        let (list, current) = strip(sessions, memory: memory.value, screen: screen, draft: director.draft, sprouts: director.sprouts, asked: director.asked?.key, launchedAt: run?.at ?? 0, covered: bench.covered)
        view.look = isDark() ? .dark : .light
        var next = Strip(groups: [list], current: current)
        if let screen, screen.isCode {
            next.shown = Set(screen.keys)
            next.isSplit = screen.isSplit
            let board = director.groups
            // A half that fills the window hides the others, not their tabs.
            if screen.columns.count > 1, board.groups.count == screen.columns.count {
                next.groups = board.groups.indices.map { g in list.filter { board.group(of: $0.id) == g } }
            }
        }
        let ids = list.map(\.id), board = director.groups, isCode = screen?.isCode == true
        if isCode, !director.isLoose, !board.groups.isEmpty {
            bench.follow(board.groups.indices.map { board.members($0, in: ids) }, shown: board.groups.map(\.shown), cursor: board.focus.map(board.group) ?? board.main, isOwn: director.goal != nil)
        }
        next.groups = bench.woven(next.groups)
        next.starts = areas(next.groups.count).map { max(0, $0.minX - (seat?.minX ?? 0)) }
        if next.starts.isEmpty { next.starts = [0] }
        // A click is known here before the window tells it.
        if isCode {
            // A file that lies over a half is what the person sees there.
            next.shown = next.shown.subtracting(bench.covered).union(bench.desk.slots.compactMap(\.top))
            if let file = bench.current { next.current = file }
            // They belong to the session, and it lies under the file.
            next.hasOwn = bench.current == nil
            next.isExplorerOpen = bench.state.isOpen && !isSidebarHidden
        } else { next.hasOwn = true }
        next.active = next.groups.firstIndex { $0.contains { $0.id == next.current } } ?? board.focus.map(board.group)
        next.isMoving = curtain.wished != nil
        view.strip = next
        curtain.look = view.look
        let slot = bench.desk.slots.indices.contains(bench.active) ? bench.desk.slots[bench.active].shown : []
        bench.setRoot(sessions.first { slot.contains($0.id) }?.folder ?? (bench.root == nil ? sessions.filter { $0.folder != nil }.max { $0.focusedAt < $1.focusedAt }?.folder : nil))
        if next.current != lastCurrent { lastCurrent = next.current; bench.revealCurrent() }
        if carry == nil { placeCovers() }
    }

    private var lastCurrent: String?

    /// What is on screen while the person is there counts as read.
    private func noteSeen() {
        let now = Date()
        if memory.value.seen == nil {
            let all = Dictionary(sessions.map { ($0.id, now.timeIntervalSince1970 * 1000) }, uniquingKeysWith: max)
            if !sessions.isEmpty { memory.change { $0.seen = all } }
        }
        let ids = director.screen.map { $0.isCode && !$0.isHidden && isInFront ? Set($0.panes.compactMap(\.id)).subtracting(bench.covered) : [] } ?? []
        let gone = lastSeen.ids.subtracting(ids)
        guard !gone.isEmpty || ids != lastSeen.ids || now.timeIntervalSince(lastSeen.at) > 20 else { return }
        if !ids.isEmpty || !gone.isEmpty { memory.change { for id in ids.union(gone) { $0.seen?[id] = now.timeIntervalSince1970 * 1000 } } }
        lastSeen = (ids, now)
    }

    private func areas(_ count: Int) -> [CGRect] {
        guard let claude, let seat else { return [] }
        return halves(count, window: claude, bar: seat, edges: edges, isSidebarHidden: isSidebarHidden)
    }

    // MARK: What is on screen

    private func askSoon(_ wait: Double) { nextAsk = min(nextAsk, Date().addingTimeInterval(wait)) }

    private func ask() {
        // Looks again by itself, for what no click or file tells: often while the person is here, seldom else.
        nextAsk = Date().addingTimeInterval(isInFront ? 2 : 15)
        isAsking = true
        Task {
            await director.look()
            isAsking = false
        }
    }

    private func isDark() -> Bool {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/config.json")
        let stamp = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if stamp != theme.stamp {
            let json = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            theme = (stamp, json?["userThemeMode"] as? String)
        }
        switch theme.mode {
        case "dark": return true
        case "light": return false
        default: return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    private var theme: (stamp: Date?, mode: String?)

    // MARK: What the person asks for

    func open(_ id: String) {
        guard FileID.isFile(id) else {
            // Already there, under a file. Any other one takes the file away as it comes.
            if let g = bench.desk.slot(of: id), bench.desk.slots[g].shown.contains(id) { bench.uncover(g) } else { bench.leave(); Cover.giveBack() }
            // In the middle of another way: the cards stay until this one is done too.
            return curtain.wished == nil ? director.open(id) : moving(id) { director.open(id) }
        }
        bench.select(id)
    }

    /// From another part of the app, or from under a half that fills the window: the half where the file lies must be on screen.
    private func show(file id: String) {
        guard let screen = director.picture, let g = bench.desk.slot(of: id), let under = bench.desk.slots[g].shown.first else { return }
        if !screen.isCode || !screen.columns.contains(where: { $0.contains { $0.key == under } }) { director.open(under) }
    }

    /// Takes a session to another place: out from under its file, which stays where it is.
    private func bring(_ id: String, _ drop: Drop) {
        let was = director.groups
        bench.moved = id
        moving(id) { director.drop(id, drop) }
        bench.moved = nil
        if director.groups != was, director.groups.shown.contains(id), let g = bench.desk.slot(of: id) { bench.uncover(g) }
    }

    /// Carries out a wish that changes the halves, and hides the steps the app takes on the way. `id` is the tab in the
    /// person's hand; `name` is what they call it, when that is a file.
    private func moving(_ id: String?, name: String? = nil, _ act: () -> Void) {
        let before = director.screen.flatMap { $0.isCode && $0.expanded == nil ? $0 : nil }, places = areas(before?.columns.count ?? 0)
        act()
        guard let goal = director.goal, let before, before.keys != goal.shown, let area = areas(1).first else { return curtain.dim() }
        let columns = areas(goal.groups.count), way = director.way
        var halves: [Curtain.Half] = []
        for (g, group) in goal.groups.enumerated() where columns.indices.contains(g) {
            guard let key = group.shown.first else { continue }
            let from = before.columns.firstIndex { $0.contains { $0.key == key } }.flatMap { places.indices.contains($0) ? places[$0] : nil }
            let isMoved = from.map { abs($0.minX - columns[g].minX) > 1 || abs($0.width - columns[g].width) > 1 } ?? true
            // In one step the app does it well by itself; in more, each half would come and go.
            guard way.isRough || isMoved && (way.steps > 1 || from == nil || key == id) else { continue }
            // A file is the bar's own: it lies in its new place already, and hides what the app does under it.
            if key != id, bench.top(g) != nil { continue }
            let title = key == id ? name : nil
            halves.append(Curtain.Half(key: key, title: title ?? view.tabs.first { $0.id == key }?.title ?? Session.newTitle, frame: columns[g], from: from))
        }
        guard !halves.isEmpty else { return curtain.dim() }
        raise(over: area)
        curtain.cover(halves, first: id, wished: goal.shown)
        show()
    }

    /// Right under the bar, above the files.
    private func raise(over area: CGRect) {
        guard let claude else { return }
        // The window's own edge and the line under its title row stay.
        let inside = CGRect(x: area.minX, y: claude.minY + Seat.titleRow + 1, width: claude.maxX - 1 - area.minX, height: claude.height - Seat.titleRow - 2)
        curtain.stand(over: inside, cocoa: cocoa(inside))
        stackCurtain()
    }

    /// Above the files and under the bar, but behind whatever covers the window there.
    private func stackCurtain() {
        guard let number else { return }
        let one = curtain.panel, isFree = !windows.isCovered(curtain.area, above: number), level: NSWindow.Level = isFree ? .floating : .normal
        let isNew = !one.isVisible || one.level != level
        if isNew { one.level = level }
        if !isFree {
            if isNew || !windows.isRight(one.windowNumber, above: number) { one.order(.above, relativeTo: windows.topOwn(above: number, but: one.windowNumber) ?? number) }
        } else if isNew {
            if panel.isVisible, panel.level == .floating { one.orderFrontRegardless(); one.order(.below, relativeTo: panel.windowNumber) } else { one.orderFrontRegardless() }
        }
    }

    /// What the buttons do is meant for the half where the person works: also when that is a file.
    private func bringCursor() {
        let board = director.groups
        if bench.on != nil, director.picture?.isCode == true, board.groups.count > 1, board.focus.map(board.group) != bench.active { director.pick(bench.active) }
    }

    func openNew() {
        bringCursor()
        bench.uncover(bench.active)
        director.openNew()
    }

    func close(_ id: String) {
        guard !FileID.isFile(id) else { return bench.close(id) }
        let file = bench.on == nil ? nil : bench.current
        if director.goal == nil { bench.closing = bench.desk }
        bench.moved = id
        director.close(id)
        bench.moved = nil
        // Its half went too: the person stays in the file, in the half beside.
        if let file, bench.current != file { bench.select(file) }
    }
    func pin(_ id: String) { bench.pin(id) }

    func reorder(_ ids: [String]) {
        director.seat(ids.filter { !FileID.isFile($0) })
        memory.change { $0.order = ids.filter(Session.isSafe) }
        bench.reorder(ids)
    }

    func toggleSplit() { bringCursor(); moving(nil) { director.toggle() } }

    // MARK: Files

    private func slot(_ group: Int) -> Int {
        guard let screen = director.picture, let key = screen.keys(at: group) else { return group }
        return director.groups.group(of: key)
    }

    func openFiles(_ paths: [String], in group: Int) { for path in paths { bench.open(FileID.of(path), in: slot(group), takesKey: path == paths.last) } }

    /// The session that could stand in a new half beside half `g`: one that waits there behind the shown one.
    private func waiting(_ g: Int) -> String? {
        let board = director.groups
        guard board.groups.indices.contains(g) else { return nil }
        return board.members(g, in: director.tabs()).last { Session.isSafe($0) && !board.shown.contains($0) }
    }

    /// A half always has a session under its file.
    private func splitOff(_ id: String, _ g: Int, _ side: Side) {
        guard let other = waiting(g) else { return say("Pentru încă o jumătate mai deschide o sesiune") }
        moving(other, name: view.tabs.first { $0.id == id }?.title) { director.drop(other, .beside(g, side)) }
        let board = director.groups
        guard board.shown.contains(other) else { return }
        bench.move(id, to: board.group(of: other))
    }

    /// What a file held there would do.
    private func fileTarget(_ id: String, _ group: Int?) -> (drop: Drop, frame: CGRect)? {
        guard let to = target(group) else { return nil }
        if case .beside(let g, let side) = to.drop {
            if let other = waiting(g), let next = director.board(after: .beside(g, side), of: other), director.hasRoom(for: next) { return to }
            // No session for a new half: the file goes into the half under the mouse.
            let columns = areas(max(1, director.picture?.columns.count ?? 1))
            guard let c = columns.firstIndex(where: { $0.contains(CGPoint(x: mouse.x, y: $0.midY)) }), slot(c) != bench.desk.slot(of: id) else { return nil }
            return (.into(slot(c)), columns[c])
        }
        if case .into(let g) = to.drop, g == bench.desk.slot(of: id) { return nil }
        return to
    }

    func toggleExplorer() {
        if bench.state.isOpen, !isSidebarHidden, director.picture?.isCode != false {
            let isSidebarOurs = bench.state.hasOpenedSidebar
            bench.setExplorer(false)
            if isSidebarOurs { setSidebar(isHidden: true) }
            return
        }
        var isOurs = false
        if isSidebarHidden {
            guard setSidebar(isHidden: false) else { return }
            isOurs = true
        }
        bench.setExplorer(true, hasOpenedSidebar: isOurs)
        bench.focusExplorer()
        if director.picture?.isCode == false, let id = sessions.filter({ !$0.isArchived }).max(by: { $0.focusedAt < $1.focusedAt })?.id { director.open(id) }
    }

    @discardableResult private func setSidebar(isHidden: Bool) -> Bool {
        guard ClaudeMenu.isAllowed else { window.askForMenu(); return false }
        // When the command is not there, the sidebar is as it should be already.
        if window.pressNow(isHidden ? .hideSidebar : .showSidebar) { sidebarWish = (isHidden, Date()) }
        nextLook = .distantPast
        askSoon(0.2)
        show()
        return true
    }

    /// A key that a panel of the bar got, and that belongs to the Claude app.
    private func forward(_ event: NSEvent) {
        guard ClaudeMenu.isAllowed else { return window.askForMenu() }
        guard let app = window.process, let key = event.cgEvent?.copy() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { key.postToPid(app.processIdentifier) }
    }

    /// The half where the person works goes one place left or right.
    func moveHalf(_ side: Side) -> Bool {
        guard let screen = director.picture, screen.isCode, screen.isSplit else { return false }
        bringCursor()
        moving(nil) { director.move(side) }
        return true
    }

    func openBeside(_ id: String) {
        if let path = FileID.path(id) { return bench.openFile(path, isLook: false, isBeside: true) }
        bring(id, .beside(bench.desk.slots.isEmpty ? 0 : bench.active, .right))
    }

    func pick(_ group: Int?) {
        if !isInFront { window.process?.activate() }
        guard let group, director.picture?.isCode == true else { return }
        let g = slot(group)
        if let file = bench.top(g) { return bench.select(file) }
        // Also when Claude's cursor is there already: the keyboard may still be in a file.
        bench.uncover(g)
        if view.strip.groups.count > 1 { director.pick(g) }
    }

    // MARK: The window in the person's hand

    private func handle() -> WindowHandle? {
        guard ClaudeMenu.isAllowed else { window.askForMenu(); return nil }
        guard let claude, let app = window.process, let one = WindowHandle(frame: claude, in: app), !one.isFullScreen else { return nil }
        return one
    }

    func grab(_ pull: Pull, from: NSPoint) -> Bool {
        if !isInFront { window.process?.activate() }
        guard let one = handle(), let claude else { return false }
        // The window stays under the very point that was taken, however late this comes.
        carry = (pull, one, claude, CGPoint(x: from.x, y: mainTop - from.y), claude)
        return true
    }

    func pull() {
        guard let carry, claude != nil else { return }
        let d = CGSize(width: mouse.x - carry.from.x, height: mouse.y - carry.from.y)
        // Not under the menu bar of the screen the mouse is on.
        let goal = carry.pull.frame(from: carry.start, by: d, ceiling: carry.pull == .move ? mouseTop : min(carry.start.minY, screenTop(for: carry.start)))
        self.carry?.goal = goal
        if carry.pull == .move {
            put(goal)
            carry.window.place(at: goal.origin)
        } else if let real = carry.window.set(goal, pull: .top) {
            put(real)
        }
    }

    /// The bar on a window that is there at this very moment.
    private func put(_ frame: CGRect) {
        let wasUp = curtain.wished != nil
        if frame != claude { curtain.end() }
        claude = frame
        let next = seat(on: frame)
        let isOther = next.size != seat?.size
        seat = next
        panel.setFrame(cocoa(next), display: isOther)
        if isOther || wasUp { show() }
        placeCovers()
    }

    func letGoOfWindow() {
        guard let last = carry else { return }
        carry = nil
        // Not on screen now: it stays where it was put last.
        guard claude != nil else { return lookNow() }
        if last.pull == .move {
            // Where it was put, not where the list last saw it.
            let end = landed(last.goal, mouse: mouse, screens: NSScreen.screens.map { cocoa($0.visibleFrame) }, whole: NSScreen.screens.map { cocoa($0.frame) })
            if end != claude { put(end) }
            last.window.place(at: end.origin)
        } else if last.window.frame != last.goal {
            // A slow answer on the way must not leave it half done.
            last.window.set(last.goal, pull: .top)
        }
        lookNow()
        restsAt = Date().addingTimeInterval(0.1)
    }

    func fillScreen() {
        let wish = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
        guard wish != "None", let one = handle() else { return }
        if wish == "Minimize" { return one.minimize() }
        guard let now = one.frame ?? claude else { return }
        let rect = cocoa(now)
        guard let screen = NSScreen.screens.max(by: { area($0.frame.intersection(rect)) < area($1.frame.intersection(rect)) })?.visibleFrame else { return }
        let next = filled(now, screen: CGRect(x: screen.minX, y: mainTop - screen.maxY, width: screen.width, height: screen.height), before: beforeFill)
        if next.width * next.height > now.width * now.height { beforeFill = now }
        one.set(next)
        lookNow()
    }

    /// The top of the free part of the screen under the mouse.
    private var mouseTop: CGFloat {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.screens.first
        return mainTop - (screen?.visibleFrame.maxY ?? 0)
    }

    private func say(_ note: String, for seconds: Double = 5, onClick: (() -> Void)? = nil) {
        notes += 1
        let mine = notes
        view.note = note
        view.onNote = onClick
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.notes == mine { self?.view.note = nil; self?.view.onNote = nil }
        }
    }

    // MARK: The permission

    private func sayPermission(_ text: String, for seconds: Double) {
        guard !ClaudeMenu.isAllowed else { return }
        isWaiting = true
        say(text, for: seconds) { [weak self] in self?.askPermission() }
        permissionNote = notes
    }

    private func askPermission() {
        guard !isAskingPermission else { return }
        isAskingPermission = true
        isWaiting = true
        window.note("asks for the permission")
        say("Apasă butonul spre setări (Open System Settings), apoi pornește «Bara Sesiuni»", for: 180) { [weak self] in self?.askPermission() }
        permissionNote = notes
        Task {
            await ClaudeMenu.askPerson()
            isAskingPermission = false
        }
    }

    /// The person switched it on: the note about it goes away by itself.
    private func lookAtPermission() {
        guard isWaiting, ClaudeMenu.isAllowed else { return }
        isWaiting = false
        window.note("allowed")
        // Another note may stand there by now.
        if notes == permissionNote || view.note == nil { say("Gata, bara are voie. Acum merge totul", for: 5) }
    }

    // MARK: Dragging a tab out

    /// The group a drop is meant for, counted with the halves that another one hides.
    private func real(_ drop: Drop) -> Drop {
        guard let screen = director.picture, screen.expanded != nil, let key = screen.keys(at: 0) else { return drop }
        let g = director.groups.group(of: key)
        switch drop { case .into: return .into(g); case .beside(_, let side): return .beside(g, side) }
    }

    /// What a tab held there would do, and the part of the window to light up.
    private func target(_ group: Int?) -> (drop: Drop, frame: CGRect)? {
        let columns = areas(max(1, director.picture?.isCode == true ? director.picture!.columns.count : 1))
        if let group { return columns.indices.contains(group) ? (real(.into(group)), columns[group]) : nil }
        // The title row counts too: a short pull ends there.
        guard let claude, let seat, claude.contains(mouse), mouse.y >= seat.maxY, let top = columns.first?.minY else { return nil }
        return dropZone(at: CGPoint(x: mouse.x, y: max(mouse.y, top)), of: columns).map { (real($0.drop), $0.frame) }
    }

    func drop(_ id: String, on group: Int?, order ids: [String]?) {
        if FileID.isFile(id) {
            switch fileTarget(id, group)?.drop {
            case .into(let g)?: bench.move(id, to: g, order: ids)
            case .beside(let g, let side)?: splitOff(id, g, side)
            case nil: break
            }
            return
        }
        guard let to = target(group) else { return }
        // First the drop: the half it leaves shows the next tab of the old order.
        bring(id, to.drop)
        if let ids { reorder(ids) }
    }

    func dragging(_ tab: Tab?, over group: Int?) {
        if view.isDragging, Date() > nextWarm { nextWarm = Date().addingTimeInterval(0.8); nextAsk = .distantPast }
        if tab != nil, group == nil { ghost.show(view.heldPicture, look: view.look, at: NSEvent.mouseLocation) } else { ghost.drop() }
        if let tab, tab.file != nil {
            guard let to = fileTarget(tab.id, group) else { return curtain.dim() }
            return light(to.frame)
        }
        guard let tab, let to = target(group), let next = director.board(after: to.drop, of: tab.id), director.hasRoom(for: next) else { return curtain.dim() }
        var frame = to.frame
        let count = director.groups.groups.count
        if next.groups.count == 1, count > 1 {
            frame = areas(1)[0]
        } else if tab.id == Pane.mainDraft, case .into = to.drop {
            // The app shows its new session in the main half only.
            let columns = areas(count)
            if columns.indices.contains(director.groups.main) { frame = columns[director.groups.main] }
        }
        light(frame)
    }

    private func light(_ frame: CGRect) {
        guard let area = areas(1).first, curtain.wished == nil else { return }
        raise(over: area)
        curtain.shine(frame)
    }

    // MARK: Menu

    func menu(for id: String?) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ run: @escaping () -> Void) {
            let item = Item(title: title, run: run)
            menu.addItem(item)
        }
        let board = director.groups
        let isSplit = director.picture?.isCode == true && director.picture?.isSplit == true
        if let id, let path = FileID.path(id) {
            add("Deschide") { self.open(id) }
            if let g = bench.desk.slot(of: id) {
                for other in bench.desk.slots.indices where other != g {
                    add(bench.desk.slots.count == 2 ? "Mută în cealaltă jumătate" : "Mută în jumătatea \(other + 1)") { self.bench.move(id, to: other) }
                }
            }
            menu.addItem(.separator())
            add("Arată în Explorer") { if !self.bench.state.isOpen || self.isSidebarHidden { self.toggleExplorer() }; self.bench.explorer.reveal(path) }
            add("Arată în Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            add("Deschide cu aplicația ei") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            add("Copiază calea") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(path, forType: .string) }
            menu.addItem(.separator())
            add("Închide tab-ul") { self.close(id) }
            if bench.desk.files.count > 1 { add("Închide celelalte fișiere") { self.bench.closeOthers(than: id) } }
            menu.addItem(.separator())
        } else if let id {
            add("Deschide") { self.open(id) }
            for (title, side) in [("Deschide alăturat, la dreapta", Side.right), ("Deschide alăturat, la stânga", .left)] {
                let drop = Drop.beside(bench.desk.slots.isEmpty ? 0 : bench.active, side)
                if director.board(after: drop, of: id) != nil { add(title) { self.bring(id, drop) } }
            }
            if isSplit, id != Pane.mainDraft {
                for g in board.groups.indices where g != board.group(of: id) {
                    add(board.groups.count == 2 ? "Mută în cealaltă jumătate" : "Mută în jumătatea \(g + 1)") { self.bring(id, .into(g)) }
                }
            }
            if isSplit, board.shown.contains(id) { add("Păstrează doar jumătatea asta") { self.director.keepOnly(id) } }
            menu.addItem(.separator())
            add("Închide tab-ul") { self.close(id) }
            add("Închide celelalte tab-uri") { self.director.closeOthers(id) }
            menu.addItem(.separator())
        }
        if isSplit { add("O singură sesiune pe ecran") { self.toggleSplit() } }
        add("Sesiune nouă") { self.openNew() }
        add(bench.state.isOpen && !isSidebarHidden ? "Ascunde Explorer" : "Arată Explorer") { self.toggleExplorer() }
        if view.tabs.count > 1 {
            let all = NSMenuItem(title: "Toate tab-urile", action: nil, keyEquivalent: "")
            let list = NSMenu()
            for tab in view.tabs {
                let item = Item(title: tab.title.count > 60 ? tab.title.prefix(59) + "…" : tab.title) { self.open(tab.id) }
                item.state = tab.id == view.current ? .on : .off
                list.addItem(item)
            }
            all.submenu = list
            menu.addItem(all)
        }
        menu.addItem(.separator())
        if !ClaudeMenu.isAllowed { add("Dă voie barei să mute fereastra și să închidă jumătăți…") { self.askPermission() } }
        let isOn = SMAppService.mainApp.status == .enabled
        let login = Item(title: "Pornește odată cu Mac-ul") {
            do { try isOn ? SMAppService.mainApp.unregister() : SMAppService.mainApp.register() } catch { self.say("Mac-ul nu a permis: \(error.localizedDescription)") }
        }
        login.state = isOn ? .on : .off
        menu.addItem(login)
        add("Oprește bara") { NSApp.terminate(nil) }
        return menu
    }

    final class Item: NSMenuItem {
        private let run: () -> Void
        init(title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }
        required init(coder: NSCoder) { fatalError() }
        @objc private func fire() { run() }
    }
}

switch CommandLine.arguments.dropFirst().first {
case "--test":
    Task { await runTests() }
    RunLoop.main.run()
// Before it is removed: it no longer starts with the Mac.
case "--forget": if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
case "--picture": MainActor.assumeIsolated { drawPicture(to: CommandLine.arguments[2]) }
case "--speed": Task { await measureFiles() }; NSApplication.shared.setActivationPolicy(.prohibited); RunLoop.main.run()
case "--scroll": NSApplication.shared.setActivationPolicy(.accessory); Task { await measureScroll(); exit(0) }; NSApplication.shared.run()
case "--drag": NSApplication.shared.setActivationPolicy(.accessory); Task { await measureDrag(to: CommandLine.arguments[2]); exit(0) }; NSApplication.shared.run()
case "--motion": NSApplication.shared.setActivationPolicy(.prohibited); Task { await filmMotion(to: CommandLine.arguments[2]); exit(0) }; RunLoop.main.run()
case "--files": Task { await drawFiles(to: CommandLine.arguments[2], folder: CommandLine.arguments[3], file: CommandLine.arguments[4], isLight: CommandLine.arguments.count > 5) }; NSApplication.shared.setActivationPolicy(.prohibited); RunLoop.main.run()
default:
    let app = NSApplication.shared
    // A newer copy takes the place of the one that runs.
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-").filter { $0.processIdentifier != getpid() }
    others.forEach { $0.terminate() }
    for _ in 0..<30 where others.contains(where: { kill($0.processIdentifier, 0) == 0 }) { usleep(100_000) }
    for old in others where kill(old.processIdentifier, 0) == 0 { old.forceTerminate() }
    app.setActivationPolicy(.accessory)
    let bar = MainActor.assumeIsolated { Bar() }
    app.delegate = bar
    withExtendedLifetime(bar) { app.run() }
}
