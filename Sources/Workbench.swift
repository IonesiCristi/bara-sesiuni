import AppKit

/// A panel over a part of the Claude window that can have the keyboard, while Claude stays the app in front.
class Cover: NSPanel {
    /// Only what the person touched, or what the bar chose, may take the keyboard: AppKit must not pass it on by itself.
    private var isOpenToKey = false
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onTouch: () -> Void = {}
    var onFocus: () -> Void = {}
    private let box = NSView()

    required init(corners: CACornerMask) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        box.wantsLayer = true
        box.layer?.masksToBounds = true
        contentView = box
        round(corners)
    }

    /// The window under it has round corners.
    func round(_ corners: CACornerMask) {
        guard box.layer?.maskedCorners != corners || box.layer?.cornerRadius == 0 else { return }
        box.layer?.maskedCorners = corners
        box.layer?.cornerRadius = corners.isEmpty ? 0 : 12
    }

    var page: NSView? {
        didSet {
            guard page !== oldValue else { return }
            if oldValue?.superview === box { oldValue?.removeFromSuperview() }
            guard let page else { return }
            page.frame = box.bounds
            page.autoresizingMask = [.width, .height]
            box.addSubview(page)
        }
    }

    override var canBecomeKey: Bool { isOpenToKey }
    override var canBecomeMain: Bool { false }
    override func makeKey() { isOpenToKey = true; super.makeKey() }
    override func becomeKey() { super.becomeKey(); onFocus() }
    override func resignKey() { super.resignKey(); lose() }
    func lose() { isOpenToKey = false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown: isOpenToKey = true; onTouch(); if !isKeyWindow { super.makeKey() }
        case .keyDown where onKey(event): return
        default: break
        }
        super.sendEvent(event)
    }

    /// The Claude window has the keyboard again, and this panel stays where it is.
    static func giveBack() { handBack() }
    /// The tests have panels that are never on screen, and a keyboard of their own.
    static var handBack: @MainActor () -> Void = {
        guard let now = NSApp.keyWindow as? Cover else { return }
        // For a moment another panel has it, and goes: the system then gives it to the app in front.
        let step = Cover(corners: [])
        step.setFrame(NSRect(x: now.frame.minX, y: now.frame.minY, width: 1, height: 1), display: false)
        step.alphaValue = 0
        step.level = now.level
        step.orderFrontRegardless()
        step.makeKey()
        step.orderOut(nil)
        step.close()
    }
}

/// What is kept of the explorer between runs.
struct ExplorerMemory: Codable, Equatable {
    var isOpen = false
    var unfolded: [String] = []
    /// The bar opened the sidebar for it, and closes it again.
    var hasOpenedSidebar = false
}

/// The files: the explorer at the left, and the open files over the halves.
@MainActor final class Workbench: ExplorerHost {
    private(set) var desk = Desk()
    private(set) var pages: [String: FilePage] = [:]
    let explorer = ExplorerView()
    private(set) var state = ExplorerMemory()
    /// The half whose file the person touched last. Nil: they are where Claude's cursor is.
    private(set) var on: Int?
    /// The half with Claude's cursor.
    private var cursor = 0
    private(set) var root: String?
    private var look = Look.dark
    private let kind: Cover.Type
    private(set) lazy var explorerCover = kind.init(corners: .layerMinXMinYCorner)
    private(set) var covers: [Int: Cover] = [:]
    /// Which slot lies where now.
    private var places: [Int: CGRect] = [:]
    private var explorerPlace: CGRect?
    /// The keyboard was here when Claude went to the back, or must come here once Claude is in front.
    private(set) var wantsKey: String?

    /// Something that the bar shows is another one.
    var changed: () -> Void = {}
    /// Something that outlives the bar is another one.
    var save: () -> Void = {}
    var say: (String) -> Void = { _ in }
    var isInFront: () -> Bool = { true }
    var activate: () -> Void = {}
    /// A key with ⌘ that is meant for the Claude app.
    var forward: (NSEvent) -> Void = { _ in }
    var openNew: () -> Void = {}
    var toggleExplorer: () -> Void = {}
    /// Puts the file in a new half beside half `g`.
    var splitOff: (String, Int, Side) -> Void = { _, _, _ in }
    /// Claude's cursor must go to half `g`.
    var goTo: (Int) -> Void = { _ in }
    /// The half of a file that was just opened must be on screen.
    var bringUp: (String) -> Void = { _ in }
    /// The session that the person is taking to another place right now.
    var moved: String?
    /// The files as they lay over halves that are gone for now: Claude was started anew.
    private var parted: Desk?
    private var isComing = false
    /// The files as they lay when the person closed a half: it may have to stay after all.
    var closing: Desk?
    /// The panels were out of sight, and the keyboard with them.
    private var isBack = false
    private var isFromList = false
    /// The person is in the list of files, also when the Claude window took the keyboard for a moment.
    private var isInList = false
    /// The person is in another window of the Claude app: nothing calls them away from there.
    private(set) var isAway = false

    init(_ kind: Cover.Type = Cover.self) {
        self.kind = kind
        explorer.host = self
        explorer.foldsChanged = { [weak self] in
            guard let self else { return }
            state.unfolded = explorer.unfolded.sorted()
            save()
        }
        explorer.filesStirred = { [weak self] in self?.checkDisk() }
    }

    func restore(_ desk: Desk?, _ state: ExplorerMemory?) {
        if let desk { self.desk = desk; halvesMayGo() }
        if let state { self.state = state; explorer.unfolded = Set(state.unfolded) }
        // What was not saved shows its dot from the start.
        for id in self.desk.files where FileID.path(id).flatMap(Unsaved.of) != nil { _ = page(id) }
    }

    // MARK: Files over halves

    var active: Int { min(on ?? cursor, max(0, desk.slots.count - 1)) }
    func top(_ g: Int) -> String? { desk.slots.indices.contains(g) ? desk.slots[g].top : nil }
    /// The file the person sees in the half where they are.
    var current: String? { top(active) }
    /// The sessions that lie under a file.
    var covered: Set<String> { Set(desk.slots.filter { $0.top != nil }.flatMap(\.shown)) }

    /// The halves as they are now, or as they will be in a moment.
    /// `isOwn`: the bar itself is bringing the window there.
    func follow(_ groups: [[String]], shown: [[String]], cursor: Int, isOwn: Bool = false) {
        let was = desk, held = on.flatMap(top), wasAt = self.cursor
        desk.follow(groups, shown: shown, moved: moved)
        if isComing, let old = parted, groups.count > 1 {
            if old.slots.map({ Set($0.shown) }) == shown.map({ Set($0) }) { desk.returned(to: old) }
            (parted, isComing) = (nil, false)
        }
        if !isOwn, let old = closing {
            closing = nil
            // The half stayed: the files lie where they lay.
            if old.slots.map({ Set($0.shown) }) == shown.map({ Set($0) }), old.slots.map({ Set($0.files) }) != desk.slots.map({ Set($0.files) }) { desk.returned(to: old) }
        }
        // The halves may be counted anew: the person stays with the file.
        if let held { on = desk.slot(of: held).flatMap { top($0) == held ? $0 : nil } }
        if self.cursor != cursor { self.cursor = cursor }
        if let on, top(on) == nil { self.on = nil }
        // The bar brings Claude's cursor under a file: the person is in the file then, and so is the keyboard.
        if isOwn, !isAway, on == nil, desk.slots.map(\.shown) != was.slots.map(\.shown) || cursor != wasAt, !explorerCover.isKeyWindow, let file = top(active) { (on, wantsKey) = (active, file) }
        if desk != was { settle(was) }
    }

    /// Another run of Claude begins: it may show one half only, until the person wants the others back.
    func halvesMayGo() { if desk.slots.count > 1 { parted = desk } }
    /// And now they are coming.
    func halvesCome() { isComing = parted != nil }

    func rename(session old: String, to new: String) {
        let was = desk
        desk.rename(session: old, to: new)
        if desk != was { settle(was) }
    }

    private func edit(_ change: (inout Desk) -> Void) {
        let was = desk
        change(&desk)
        if let on, top(on) == nil { self.on = nil }
        if desk != was { settle(was) }
        changed()
    }

    private func settle(_ was: Desk) {
        for id in Set(pages.keys).subtracting(desk.files) { pages.removeValue(forKey: id)?.keep() }
        save()
    }

    private func page(_ id: String) -> FilePage {
        if let one = pages[id] { return one }
        let one = FilePage(path: FileID.path(id) ?? "", look: look)
        one.root = root
        one.openFiles = { [weak self, weak one] paths in
            guard let self, let one, let g = desk.slot(of: FileID.of(one.path)) else { return }
            for path in paths { open(FileID.of(path), in: g, takesKey: path == paths.last) }
        }
        one.changed = { [weak self, weak one] in
            guard let self, let one else { return }
            // What was changed stays: no other file takes its place.
            if one.isDirty { desk.pin(FileID.of(one.path)) }
            changed()
        }
        pages[id] = one
        return one
    }

    func openFile(_ path: String, isLook: Bool, isBeside: Bool) {
        let id = FileID.of(path)
        guard !desk.slots.isEmpty else { return say("Deschide întâi o sesiune") }
        if isBeside {
            guard desk.slots.count > 1 else { return splitOff(id, active, .right) }
            return open(id, in: active + 1 < desk.slots.count ? active + 1 : active - 1, isLook: isLook, takesKey: !isLook)
        }
        // Already open in another half: it is shown there.
        open(id, in: desk.slot(of: id) ?? active, isLook: isLook, takesKey: !isLook)
    }

    /// `takesKey`: the person goes on in the file; else in the explorer.
    func open(_ id: String, in g: Int, isLook: Bool = false, takesKey: Bool = true) {
        guard desk.slots.indices.contains(g) else { return }
        let page = page(id)
        page.checkDisk()
        on = g
        edit { $0.open(id, in: g, isLook: isLook) }
        bringUp(id)
        if takesKey { focus(id) }
    }

    /// A click on its tab.
    func select(_ id: String) { if let g = desk.slot(of: id) { open(id, in: g, isLook: desk.slots[g].preview == id) } }

    private func focus(_ id: String) {
        guard let g = desk.slot(of: id), let cover = covers[g], cover.isVisible else { wantsKey = id; return }
        guard isInFront() else { wantsKey = id; return activate() }
        wantsKey = nil
        cover.makeKey()
        page(id).focusBody()
    }

    /// The person goes to the session of half `g`.
    func uncover(_ g: Int) {
        (on, wantsKey, isInList, isAway) = (nil, nil, false, false)
        let isHeld = covers[g]?.isKeyWindow == true && top(g) != nil
        edit { $0.uncover(g) }
        // A panel that goes gives the keyboard back by itself.
        if !isHeld { Cover.giveBack() }
    }

    /// The person clicked into the chat of a half.
    func leave() { (wantsKey, isInList, isAway) = (nil, false, false); if on != nil { on = nil; changed() } }

    func pin(_ id: String) { edit { $0.pin(id) } }

    func move(_ id: String, to g: Int, order: [String]? = nil) {
        guard desk.slots.indices.contains(g) else { return }
        let page = page(id)
        page.checkDisk()
        on = g
        edit { desk in
            desk.open(id, in: g, isLook: false)
            if let order { for i in desk.slots.indices { desk.reorder(order.filter(desk.slots[i].order.contains), in: i) } }
        }
        bringUp(id)
        focus(id)
    }

    /// `ids` is every tab of the bar in its new order.
    func reorder(_ ids: [String]) {
        edit { desk in
            for g in desk.slots.indices { desk.reorder(ids.filter(desk.slots[g].order.contains), in: g) }
        }
    }

    func close(_ id: String) {
        guard let page = pages[id], page.isDirty else { return drop(id) }
        select(id)
        page.ask("Salvezi modificările din «\((page.path as NSString).lastPathComponent)»?", [
            ("Salvează", { [weak self, weak page] in page?.dismiss(); if page?.save() == true { self?.drop(id) } }),
            ("Nu salva", { [weak self, weak page] in page?.dismiss(); page?.revert(); self?.drop(id) }),
            ("Renunță", { [weak page] in page?.dismiss(); page?.focusBody() }),
        ], takesReturn: true)
    }

    private func drop(_ id: String) {
        pages[id]?.forget()
        pages[id] = nil
        let g = desk.slot(of: id), isHeld = g.flatMap { covers[$0] }?.isKeyWindow == true, wasHere = g == active
        edit { $0.take(id) }
        guard let g else { return }
        // The person stays in the half where they were.
        if let next = top(g) { if isHeld { on = g; focus(next) } } else if wasHere, isInFront(), !explorerCover.isKeyWindow { goTo(g) }
    }

    func closeOthers(than id: String) { for one in desk.files where one != id && pages[one]?.isDirty != true { drop(one) } }

    func fileMoved(_ old: String, to new: String) {
        func change(_ path: String) -> String? { path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : nil }
        // Another open file that was at the new place is gone.
        for id in desk.files where FileID.path(id).flatMap(change) != nil {
            let next = FileID.of(change(FileID.path(id)!)!)
            if desk.files.contains(next) { drop(next) }
        }
        var next: [String: FilePage] = [:]
        for (id, page) in pages {
            if let to = change(page.path) { page.moved(to: to); next[FileID.of(to)] = page } else { next[id] = page }
        }
        pages = next
        edit { $0.rename(change) }
    }

    func fileGone(_ path: String) {
        for id in desk.files { if let one = FileID.path(id), one == path || one.hasPrefix(path + "/") { drop(id) } }
    }

    func isUnsaved(below path: String) -> Bool { pages.values.contains { $0.isDirty && ($0.path == path || $0.path.hasPrefix(path + "/")) } }

    /// Before the bar stops.
    func keepAll() { pages.values.forEach { $0.keep() } }

    func checkDisk() { for (g, _) in places { if let id = top(g) { pages[id]?.checkDisk() } } }

    // MARK: Tabs

    /// The tabs of the sessions with those of the files between them.
    func woven(_ groups: [[Tab]]) -> [[Tab]] {
        guard !desk.files.isEmpty else { return groups }
        let known = Dictionary(groups.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let names = Dictionary(grouping: desk.files.compactMap(FileID.path)) { ($0 as NSString).lastPathComponent }
        func tab(_ id: String) -> Tab? {
            if let one = known[id] { return one }
            guard let path = FileID.path(id) else { return nil }
            let name = (path as NSString).lastPathComponent, page = pages[id]
            // Two files with one name: the folder tells which is which.
            let title = names[name]!.count > 1 ? "\(name) — \(((path as NSString).deletingLastPathComponent as NSString).lastPathComponent)" : name
            var one = Tab(id: id, title: title, state: .idle)
            one.file = FileMark(name: name, isPreview: desk.slots.contains { $0.preview == id }, isDirty: page?.isDirty ?? false, isGone: page?.isGone ?? false)
            return one
        }
        if groups.count == desk.slots.count { return zip(groups, desk.slots).map { Desk.woven($1.order, $0.map(\.id)).compactMap(tab) } }
        return [Desk.woven(desk.slots.flatMap(\.order), groups[0].map(\.id)).compactMap(tab)] + groups.dropFirst()
    }

    // MARK: Explorer

    func hideExplorer() { toggleExplorer() }

    func setExplorer(_ isOpen: Bool, hasOpenedSidebar: Bool = false) {
        (state.isOpen, state.hasOpenedSidebar) = (isOpen, hasOpenedSidebar)
        save()
        changed()
    }

    /// The folder of the session where the person is.
    func setRoot(_ folder: String?) {
        guard let folder, folder != root else { return }
        root = folder
        for page in pages.values { page.root = folder }
        if explorerPlace != nil { explorer.show(folder) }
    }

    func revealCurrent() { if explorerPlace != nil, let id = current { explorer.reveal(FileID.path(id)) } }

    /// The keyboard goes to the explorer.
    func focusExplorer() {
        guard explorerCover.isVisible else { return }
        guard isInFront() else { wantsKey = "explorer"; return activate() }
        explorerCover.makeKey()
        explorer.takeKeys()
    }

    // MARK: Panels

    /// Puts every panel where it belongs. `halves`: the slot and the place of each half on screen; `sidebar`: the room for the explorer.
    func place(_ halves: [(slot: Int, frame: CGRect)], sidebar: CGRect?, look: Look, cocoa: (CGRect) -> NSRect, stack: (NSPanel, CGRect) -> Void) {
        if look != self.look {
            self.look = look
            explorer.look = look
            for page in pages.values { page.look = look }
        }
        explorer.look = look
        let next = state.isOpen ? sidebar : nil
        if let next {
            if explorerCover.page == nil {
                explorerCover.page = explorer
                explorerCover.onKey = { [weak self] in self?.key($0, page: nil) ?? false }
                explorerCover.onFocus = { [weak self] in self?.isInList = true; self?.isAway = false }
                explorerCover.onTouch = { [weak self] in
                    guard let self, !isInFront() else { return }
                    wantsKey = "explorer"
                    activate()
                }
            }
            put(explorerCover, next, cocoa, stack)
            if explorerPlace == nil { explorerPlace = next; explorer.show(root); revealCurrent() }
        } else {
            if explorerCover.isVisible { explorerCover.orderOut(nil) }
            // The person goes on in the file they see, not in the chat under it.
            if isInList { isInList = false; if wantsKey == nil || wantsKey == "explorer" { wantsKey = current } }
        }
        explorerPlace = next
        explorer.isAsleep = next == nil

        // The halves may be counted anew: the file then lies in another panel, and the keyboard goes along.
        let held = covers.values.first { $0.isKeyWindow }?.page as? FilePage
        var now: [Int: CGRect] = [:]
        for (i, half) in halves.enumerated() {
            guard let id = top(half.slot) else { continue }
            now[half.slot] = half.frame
            let cover = covers[half.slot] ?? newCover(half.slot)
            cover.round(i == halves.count - 1 ? .layerMaxXMinYCorner : [])
            let page = page(id)
            if cover.page !== page || page.window !== cover {
                let isHeld = cover.isKeyWindow
                cover.page = nil
                cover.page = page
                page.checkDisk()
                if isHeld { page.focusBody() }
            }
            put(cover, half.frame, cocoa, stack)
        }
        places = now
        if let held, let cover = covers.first(where: { now[$0.key] != nil && $0.value.page === held })?.value, !cover.isKeyWindow {
            cover.makeKey()
            held.focusBody()
        }
        // Also a panel that is hidden already: its page may lie in another one by now.
        for (g, cover) in covers where now[g] == nil && cover.page != nil {
            cover.orderOut(nil)
            cover.page = nil
        }
        // Settled the first time they are back, with or without a file.
        if isBack { isBack = false; if wantsKey == nil { wantsKey = isInList ? "explorer" : current } }
        // A file that is not on top any more waits for no keys.
        if let want = wantsKey, want != "explorer", desk.slot(of: want).flatMap(top) != want { wantsKey = nil }
        if let want = wantsKey, isInFront() {
            if want == "explorer" { wantsKey = nil; focusExplorer() } else if let g = desk.slot(of: want), top(g) == want, covers[g]?.isVisible == true { focus(want) }
        }
    }

    private func put(_ cover: Cover, _ frame: CGRect, _ cocoa: (CGRect) -> NSRect, _ stack: (NSPanel, CGRect) -> Void) {
        // On whole points, as macOS itself puts it: else it never stands "right", and is put and drawn anew at every look.
        let there = cocoa(frame), x = there.minX.rounded(), y = there.minY.rounded()
        let goal = NSRect(x: x, y: y, width: there.maxX.rounded() - x, height: there.maxY.rounded() - y)
        if cover.frame != goal { cover.setFrame(goal, display: true) }
        stack(cover, frame)
    }

    func hideAll() {
        for cover in [explorerCover] + covers.values where cover.isVisible && cover.isOnActiveSpace { cover.orderOut(nil) }
        if !places.isEmpty || explorerPlace != nil { isBack = true }
        (explorerPlace, places) = (nil, [:])
        explorer.isAsleep = true
    }

    private func newCover(_ g: Int) -> Cover {
        let one = kind.init(corners: [])
        one.onKey = { [weak self, weak one] in self?.key($0, page: one?.page as? FilePage) ?? false }
        one.onFocus = { [weak self] in
            guard let self else { return }
            (isInList, isAway) = (false, false)
            guard on != g, top(g) != nil else { return }
            on = g
            changed()
        }
        one.onTouch = { [weak self] in
            guard let self, let id = top(g) else { return }
            explorer.leaveName()
            if on != g { on = g; changed() }
            if !isInFront() { wantsKey = id; activate() }
        }
        covers[g] = one
        return one
    }

    /// The app's log says that session `id` has the cursor now. Under a file, and not by the bar's own doing: a click on
    /// a notification, or the app's own search. The person wants to see it.
    func heard(_ id: String?, isOwn: Bool) {
        defer { lastHeard = id }
        guard let id, let g = desk.slots.firstIndex(where: { $0.shown.contains(id) }) else { return }
        if isOwn {
            // A step of the bar in another half: the person stays in the list or in their file, and the keyboard with them.
            if isAway { return }
            if isInList { if !explorerCover.isKeyWindow { wantsKey = "explorer"; changed() } }
            else if let on, let file = top(on), covers[on]?.isKeyWindow != true { wantsKey = file; changed() }
            return
        }
        if !explorerCover.isKeyWindow { isInList = false }
        if top(g) == nil { if on != nil, on != g { leave() } } else if id != lastHeard { uncover(g) }
    }
    private var lastHeard: String?

    /// Whether `p` lies under a file or the explorer.
    func isCovered(_ p: CGPoint) -> Bool { explorerPlace?.contains(p) == true || places.values.contains { $0.contains(p) } }

    /// Another app comes to the front: when the person returns, they go on in the list of files.
    func wentToBack() { if isInList { wantsKey = "explorer" } }

    func cameElsewhere() { (wantsKey, isBack, isInList, isAway) = (nil, false, false, true) }

    /// The mouse takes a line or an edge, and lets it go: the person goes on where they were.
    func linePressed() { isFromList = isInList }
    func lineReleased() {
        if isFromList { (isFromList, wantsKey) = (false, "explorer") }
        cameToFront()
    }

    /// The Claude app came to the front, not by a click into its chat: what is typed goes to what the person sees.
    func cameToFront() {
        isAway = false
        if wantsKey == nil, let id = current { wantsKey = id }
        changed()
    }

    // MARK: Keys

    func key(_ event: NSEvent, page: FilePage?) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control]), letter = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if page?.key(event) == true { return true }
        if page == nil, explorer.command(event) { return true }
        guard mods.contains(.command) else { return false }
        if mods.isDisjoint(with: [.option, .control]) {
            // Return, moving and deleting belong to the text, the list, or the name that is being written.
            if [36, 51, 76, 115, 116, 117, 119, 121, 123, 124, 125, 126].contains(event.keyCode) { return false }
            // What edits never goes into a chat that nobody sees.
            if ["a", "c", "v", "x", "z"].contains(letter) { return true }
        }
        switch (letter, mods) {
        case ("w", .command): if let id = page.map({ FileID.of($0.path) }) ?? current { close(id) } else { forward(event) }
        case ("s", .command): if let current { pages[current]?.save() }
        case ("n", .command): openNew()
        case ("e", [.command, .shift]): toggleExplorer()
        case ("f", .command) where page == nil && current.flatMap({ pages[$0]?.text }) != nil:
            // In the file the person sees, as in an editor.
            if let id = current { focus(id); _ = pages[id]?.key(event) }
        case ("k", _), (",", _), ("p", _), ("f", _), ("/", _):
            // These open something over the whole Claude window; the search only over the chat.
            let here = active
            for g in desk.slots.indices where top(g) != nil && (letter != "f" || g == here) { uncover(g) }
            isInList = false
            Cover.giveBack()
            forward(event)
        default: forward(event)
        }
        return true
    }
}
