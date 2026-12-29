import AppKit

@MainActor protocol ExplorerHost: AnyObject {
    /// `isLook`: by one click; the next look takes its place.
    func openFile(_ path: String, isLook: Bool, isBeside: Bool)
    func fileMoved(_ old: String, to new: String)
    func fileGone(_ path: String)
    func hideExplorer()
    func isUnsaved(below path: String) -> Bool
}

private final class RowView: NSTableRowView {
    var look = Look.dark
    var isHover = false { didSet { if isHover != oldValue { needsDisplay = true } } }
    override func drawBackground(in dirty: NSRect) {
        (isHover && !isSelected ? look.hover : look.strip).setFill()
        bounds.fill()
    }
    override func drawSelection(in dirty: NSRect) {
        let isKey = window?.isKeyWindow == true && window?.firstResponder === superview
        (look == .dark ? NSColor.hex(isKey ? 0x37373d : 0x2f2f33) : NSColor.hex(isKey ? 0xe0ddd2 : 0xe8e5db)).setFill()
        bounds.fill()
    }
    override var isEmphasized: Bool { get { false } set {} }
}

private final class CellView: NSView {
    var node: Node?
    var level = 0
    var isOpen = false
    var look = Look.dark
    var mark: Character?
    var isTouched = false
    var isHidden_ = false
    override var isFlipped: Bool { true }
    override var clipsToBounds: Bool { get { true } set {} }

    static func indent(_ level: Int) -> CGFloat { 8 + CGFloat(level) * 10 }

    override func draw(_ dirty: NSRect) {
        guard let node else { return }
        let x = CellView.indent(level), middle = bounds.midY
        // Thin lines that show what belongs together.
        look.line.setFill()
        for i in stride(from: 1, to: level, by: 1) { NSRect(x: CellView.indent(i) + 7, y: 0, width: 1, height: bounds.height).fill() }
        if node.isFolder {
            let path = NSBezierPath()
            if isOpen { path.move(to: NSPoint(x: x + 4, y: middle - 2)); path.line(to: NSPoint(x: x + 8, y: middle + 2)); path.line(to: NSPoint(x: x + 12, y: middle - 2)) }
            else { path.move(to: NSPoint(x: x + 6, y: middle - 4)); path.line(to: NSPoint(x: x + 10, y: middle)); path.line(to: NSPoint(x: x + 6, y: middle + 4)) }
            path.lineWidth = 1.2
            look.off.setStroke()
            path.stroke()
        }
        let isRoot = level == 0
        if !isRoot { FileIcon.draw(node.name, isFolder: node.isFolder, in: NSRect(x: x + 17, y: middle - 8, width: 16, height: 16)) }
        let colour: NSColor = switch mark {
        case "U", "A": look == .dark ? .hex(0x73c991) : .hex(0x37803f)
        case "M", "R": look == .dark ? .hex(0xe2c08d) : .hex(0x895503)
        case "D", "!": look == .dark ? .hex(0xe4676b) : .hex(0xad0707)
        default: isTouched ? (look == .dark ? .hex(0xe2c08d) : .hex(0x895503)) : look.on.withAlphaComponent(0.88)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let left = x + (isRoot ? 18 : 38), right: CGFloat = mark != nil || isTouched ? 24 : 6
        let text = NSAttributedString(string: node.name, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: isRoot ? .semibold : .regular), .foregroundColor: isHidden_ ? NSColor.clear : colour, .paragraphStyle: style])
        text.draw(with: NSRect(x: left, y: middle - 8.5, width: max(10, bounds.width - left - right), height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if let mark, !node.isFolder {
            NSAttributedString(string: String(mark), attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: colour]).draw(at: NSPoint(x: bounds.width - 19, y: middle - 7))
        } else if isTouched || mark != nil {
            colour.withAlphaComponent(0.5).setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.width - 18, y: middle - 3.5, width: 7, height: 7)).fill()
        }
    }
}

private final class Outline: NSOutlineView {
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onMenu: (Int) -> NSMenu? = { _ in nil }
    var onHover: (Int) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // The arrow and the name are drawn by the row itself, over its whole width.
    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect { rect(ofRow: row) }
    override func keyDown(with event: NSEvent) { if !onKey(event) { super.keyDown(with: event) } }
    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeKey()
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return onMenu(row)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo?["bara"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["bara": true]))
    }
    override func mouseMoved(with event: NSEvent) { onHover(row(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { onHover(-1) }
}

/// The files of the folder where the session works, at the left of the window, as in an editor.
@MainActor final class ExplorerView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate {
    weak var host: ExplorerHost?
    var look = Look.dark { didSet { if look != oldValue { dress() } } }
    private(set) var root: Node?
    /// Trees of other folders, as the person left them.
    private var others: [String: (root: Node, top: CGFloat, marks: Git.Marks, touched: Set<String>)] = [:]
    /// How often a folder was read.
    private(set) var reads = 0
    /// Folders that were open when the bar ran last.
    var unfolded: Set<String> = []
    var foldsChanged: () -> Void = {}
    private let outline = Outline()
    let scroll = QuietScroll()
    private var buttons: [NSButton] = []
    private var watch: Watch?
    /// Folders elsewhere, to which links lead that were opened.
    private var far: [String: Watch] = [:]
    private(set) var banner: Banner?
    private var why: String?
    private var marks: Git.Marks = [:]
    private var touched: Set<String> = []
    private var gitTurn = 0, isGitBusy = false, isGitLate = false
    private var gitTimer: Timer?
    /// What is written over a row: a new name, or the name of something new.
    private var writing: (field: NSTextField, node: Node?, folder: Node, isFolder: Bool)?
    /// Goes to a file once the folders above it are read.
    private var aim: String?

    static let header: CGFloat = 34

    override init(frame: NSRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: .init("name"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.rowHeight = 22
        outline.style = .plain
        outline.intercellSpacing = .zero
        outline.indentationPerLevel = 0
        outline.selectionHighlightStyle = .regular
        outline.allowsMultipleSelection = true
        outline.allowsEmptySelection = true
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.focusRingType = .none
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.doubleAction = #selector(clickedTwice)
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        outline.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        outline.onKey = { [weak self] in self?.key($0) ?? false }
        outline.onMenu = { [weak self] in self?.menu(at: $0) }
        outline.onHover = { [weak self] in self?.hovers($0) }
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        scroll.drawsBackground = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        for (symbol, tip, action) in [("doc.badge.plus", "Fișier nou", #selector(newFile)), ("folder.badge.plus", "Folder nou", #selector(newFolder)),
                                      ("arrow.clockwise", "Citește din nou", #selector(refresh)), ("rectangle.compress.vertical", "Închide toate folderele", #selector(fold)),
                                      ("xmark", "Înapoi la lista de sesiuni (⇧⌘E)", #selector(hide))] {
            let button = TouchButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: action)
            button.isBordered = false
            button.toolTip = tip
            button.symbolConfiguration = .init(pointSize: 12, weight: .regular)
            buttons.append(button)
            addSubview(button)
        }
        dress()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Also from its title and from a question.
    override func scrollWheel(with event: NSEvent) {
        // What the list has no use for comes back here.
        guard !isPassing else { return }
        isPassing = true
        scroll.scrollWheel(with: event)
        isPassing = false
    }
    private var isPassing = false

    private func dress() {
        appearance = NSAppearance(named: look == .dark ? .darkAqua : .aqua)
        outline.backgroundColor = look.strip
        scroll.backgroundColor = look.strip
        for button in buttons { button.contentTintColor = look.off }
        outline.reloadData()
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        look.strip.setFill()
        bounds.fill()
        NSAttributedString(string: "Explorer", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: look.off]).draw(at: NSPoint(x: 14, y: 9))
        if let why, root == nil || root?.children == nil {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            NSAttributedString(string: why, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: look.off, .paragraphStyle: style])
                .draw(with: NSRect(x: 16, y: 80, width: max(40, bounds.width - 32), height: 200), options: [.usesLineFragmentOrigin])
        }
    }

    override func layout() {
        super.layout()
        var x = bounds.width - 8
        for button in buttons.reversed() { x -= 24; button.frame = NSRect(x: x, y: 5, width: 24, height: 24) }
        let low = banner.map { one -> CGFloat in
            let tall = one.fit(bounds.width - 16)
            one.frame = NSRect(x: 8, y: bounds.height - tall - 8, width: bounds.width - 16, height: tall)
            return tall + 16
        } ?? 0
        scroll.frame = NSRect(x: 0, y: ExplorerView.header, width: bounds.width, height: max(0, bounds.height - ExplorerView.header - low))
        outline.tableColumns.first?.width = scroll.contentSize.width
        scroll.isHidden = root?.children == nil && why != nil
        placeWriting()
    }

    // MARK: The folder

    /// Shows the files of another folder; each keeps what was open in it.
    func show(_ folder: String?) {
        guard let folder else { if root == nil { why = "Deschide o sesiune ca să vezi fișierele ei."; needsDisplay = true }; return }
        guard folder != root?.path else { return }
        stopWriting()
        dismiss()
        if let root { others[root.path] = (root, scroll.contentView.bounds.minY, marks, touched) }
        let old = others[folder]
        let node = old?.root ?? Node(folder, isFolder: true, parent: nil)
        (root, why, marks, touched, aim, repositories) = (node, nil, old?.marks ?? [:], old?.touched ?? [], nil, [])
        outline.reloadData()
        // A folder of before stands there at once, as it was left.
        let isKnown = node.children != nil
        func settle() {
            outline.expandItem(node)
            unfold(below: node)
            if let old { scroll.contentView.scroll(to: NSPoint(x: 0, y: old.top)); scroll.reflectScrolledClipView(scroll.contentView) }
        }
        if isKnown { settle() }
        far = [:]
        watch = Watch(folder) { [weak self] folders, isPart in MainActor.assumeIsolated { self?.stirred(folders, isPart) } }
        read(node) { [weak self] in
            guard let self, root === node else { return }
            if !isKnown { settle() }
            reveal(aim)
        }
        askGit()
    }

    private func isUnfolded(_ node: Node) -> Bool { unfolded.contains(node.path) }

    private func unfold(below node: Node) {
        for child in node.children ?? [] where child.isFolder && isUnfolded(child) { outline.expandItem(child) }
    }

    /// Reads a folder away from the person's hand, then shows only what is new in it.
    private func read(_ node: Node, then: (() -> Void)? = nil) {
        guard node.isFolder else { return }
        node.isReading = true
        reads += 1
        let path = node.path
        Task {
            let (found, real) = await Task.detached(priority: .userInitiated) { () -> (Result<[Entry], Error>, String) in
                (Result { try Listing.of(path) }, Listing.real(path))
            }.value
            node.isReading = false
            node.real = real == path ? nil : real
            guard node.path == path, node === root || node.parent != nil, isHere(node) else { return }
            if let root, node.real != nil, !(real + "/").hasPrefix((root.real ?? root.path) + "/"), !far.keys.contains(where: { (real + "/").hasPrefix($0 + "/") }) {
                far[real] = Watch(real) { [weak self] folders, isPart in MainActor.assumeIsolated { self?.stirred(folders, isPart) } }
            }
            switch found {
            case .success(let entries): take(entries, node)
            case .failure(let error):
                if node === root {
                    why = (error as? CocoaError)?.code == .fileReadNoSuchFile ? "Folderul sesiunii nu mai există." : (error as? CocoaError)?.code == .fileReadNoPermission ? "Mac-ul nu lasă bara să citească folderul. Dă-i voie din System Settings → Privacy & Security → Files and Folders → Bara Sesiuni." : "Nu pot citi folderul.\n\(error.localizedDescription)"
                    stopWriting()
                    node.children = nil
                    outline.reloadData()
                    needsLayout = true
                    needsDisplay = true
                    // What waits for it would open it, and that reads it again, without end.
                    return
                }
                if node.children == nil { node.children = []; outline.reloadItem(node, reloadChildren: true) }
            }
            then?()
        }
    }

    private func isHere(_ node: Node) -> Bool {
        var up: Node? = node
        while let one = up { if one === root { return true }; up = one.parent }
        return false
    }

    private func take(_ entries: [Entry], _ node: Node) {
        let old = node.children, new = Listing.merged(old, entries, under: node)
        if node === root { why = nil; needsLayout = true; needsDisplay = true }
        guard old == nil || old! != new else { return }
        node.children = new
        guard let old, outline.isItemExpanded(node) || node === root && old.isEmpty == false else { outline.reloadItem(node, reloadChildren: true); return }
        // Rows come and go; the others stay under the mouse.
        let picked = selected
        outline.beginUpdates()
        let (was, now) = (Set(old.map(ObjectIdentifier.init)), Set(new.map(ObjectIdentifier.init)))
        let gone = IndexSet(old.indices.filter { !now.contains(ObjectIdentifier(old[$0])) }), come = IndexSet(new.indices.filter { !was.contains(ObjectIdentifier(new[$0])) })
        let isSame = old.enumerated().filter { !gone.contains($0.offset) }.map(\.element) == new.enumerated().filter { !come.contains($0.offset) }.map(\.element)
        if isSame {
            outline.removeItems(at: gone, inParent: node, withAnimation: [])
            outline.insertItems(at: come, inParent: node, withAnimation: [])
        }
        outline.endUpdates()
        if !isSame { outline.reloadItem(node, reloadChildren: true) }
        select(picked)
        unfold(below: node)
        placeWriting()
    }

    /// Something changed on the disk.
    private func stirred(_ folders: [String], _ isPart: Bool) {
        guard let root else { return }
        guard !isAsleep else { hasMissed = true; return }
        let all = Set(folders)
        func go(_ node: Node) {
            guard node.children != nil else {
                // The folder of the session may be there again.
                if node === root, !node.isReading { read(node) { [weak self] in self?.outline.expandItem(node); self?.reveal(self?.aim) } }
                return
            }
            if isPart || all.contains(node.path) || node.real.map(all.contains) == true { read(node) }
            for child in node.children! where child.isFolder { go(child) }
        }
        // The names from the system may go through a link; then everything open is read again.
        let known = [root.path, root.real].compactMap { $0 } + far.keys
        if !isPart, all.allSatisfy({ one in !known.contains { one.hasPrefix($0) } }) { return stirred([], true) }
        go(root)
        let mayMatter = all.contains { path in !path.contains("/node_modules") && !path.contains("/.git/objects") && (repositories.isEmpty || repositories.contains { path == $0 || path.hasPrefix($0 + "/") }) }
        // Not more often than every two seconds, whatever is being built there.
        if isPart || mayMatter { askGit(max(0.4, 2 - Date().timeIntervalSince(lastGit))) }
        filesStirred()
    }
    /// Open files look at the disk at once.
    var filesStirred: () -> Void = {}
    /// Out of sight it reads nothing; what it missed comes when it is shown again.
    var isAsleep = false {
        didSet { if !isAsleep, oldValue { if hasMissed { hasMissed = false; stirred([], true) } else { askGit() } } }
    }
    private var hasMissed = false
    private var repositories: [String] = []
    private var lastGit = Date.distantPast

    // MARK: Git

    private func askGit(_ wait: Double = 0) {
        // One that comes sooner stays: else a folder where something is always written would never be asked.
        if let gitTimer, gitTimer.isValid, gitTimer.fireDate <= Date().addingTimeInterval(wait) { return }
        gitTimer?.invalidate()
        gitTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.readGit() } }
    }

    private func readGit() {
        guard let root, !isAsleep else { return }
        guard !isGitBusy else { isGitLate = true; return }
        (isGitBusy, lastGit) = (true, Date())
        let path = root.path, open = loaded(root).filter { $0 !== root }.map(\.path)
        Task {
            let found = await Task.detached(priority: .utility) { () -> (Git.Marks, Set<String>, [String]) in
                var all: Git.Marks = [:]
                let homes = Git.repositories(path, open: open)
                for one in homes { all.merge(Git.marks(one)) { $1 } }
                return (all, Git.folders(all, below: path), homes)
            }.value
            isGitBusy = false
            if path == self.root?.path { repositories = found.2 }
            if path == self.root?.path, found.0 != marks || found.1 != touched {
                (marks, touched) = (found.0, found.1)
                outline.enumerateAvailableRowViews { _, row in if let cell = self.cell(row) { self.fill(cell, row) } }
            }
            if isGitLate { isGitLate = false; askGit(1) }
        }
    }

    private func loaded(_ node: Node) -> [Node] {
        guard let children = node.children else { return [] }
        return [node] + children.filter(\.isFolder).flatMap(loaded)
    }

    // MARK: Rows

    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return root == nil ? 0 : 1 }
        return node.children?.count ?? 0
    }
    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? Node)?.children?[index] ?? root! }
    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.isFolder ?? false }
    func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = RowView()
        row.look = look
        return row
    }
    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = view.makeView(withIdentifier: id, owner: nil) as? CellView ?? { let one = CellView(); one.identifier = id; one.autoresizingMask = [.width]; return one }()
        cell.node = item as? Node
        fill(cell, view.row(forItem: item))
        return cell
    }
    func outlineView(_ view: NSOutlineView, typeSelectStringFor column: NSTableColumn?, item: Any) -> String? { (item as? Node)?.name }

    private func cell(_ row: Int) -> CellView? { row < 0 ? nil : outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? CellView }

    private func fill(_ cell: CellView, _ row: Int) {
        guard let node = cell.node else { return }
        cell.look = look
        cell.level = max(0, outline.level(forItem: node))
        cell.isOpen = outline.isItemExpanded(node)
        cell.mark = node === root ? nil : marks[node.path] ?? inherited(node)
        cell.isTouched = node !== root && node.isFolder && touched.contains(node.path)
        cell.isHidden_ = writing?.node === node
        cell.toolTip = node.path
        cell.needsDisplay = true
    }

    /// Git names a new folder, not what is in it.
    private func inherited(_ node: Node) -> Character? {
        var up = node.parent
        while let one = up, one !== root { if marks[one.path] == "U" { return "U" }; up = one.parent }
        return nil
    }

    func outlineView(_ view: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        guard let node = item as? Node else { return false }
        if node.children != nil { return true }
        // First read, then open: the folder never shows empty.
        read(node) { [weak self] in
            self?.outline.expandItem(node)
            self?.unfold(below: node)
            self?.reveal(self?.aim)
        }
        return false
    }
    func outlineViewItemDidExpand(_ note: Notification) { folded(note, true) }
    func outlineViewItemDidCollapse(_ note: Notification) { folded(note, false) }
    private func folded(_ note: Notification, _ isOpen: Bool) {
        guard let node = note.userInfo?["NSObject"] as? Node else { return }
        if let cell = cell(outline.row(forItem: node)) { fill(cell, 0) }
        if node !== root { if isOpen { unfolded.insert(node.path) } else { unfolded.remove(node.path) } }
        if isOpen { read(node); unfold(below: node); askGit(0.3) }
        foldsChanged()
        placeWriting()
    }

    private func hovers(_ row: Int) {
        // Rows may have come or gone since the last one was lit.
        outline.enumerateAvailableRowViews { view, i in if let one = view as? RowView, one.isHover != (i == row) { one.isHover = i == row } }
    }

    var selected: [Node] { outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? Node } }
    private func select(_ nodes: [Node]) {
        let rows = IndexSet(nodes.map { outline.row(forItem: $0) }.filter { $0 >= 0 })
        if rows != outline.selectedRowIndexes { outline.selectRowIndexes(rows, byExtendingSelection: false) }
    }

    /// Shows where the open file stands, and opens the folders above it.
    func reveal(_ path: String?) {
        guard let path, let root, path.hasPrefix(root.path + "/") else { aim = nil; return }
        aim = path
        var node = root
        while true {
            guard let children = node.children else { if !node.isReading { read(node) { [weak self] in self?.reveal(self?.aim) } }; return }
            if node !== root, !outline.isItemExpanded(node) { outline.expandItem(node) }
            guard let next = children.first(where: { path == $0.path || $0.isFolder && path.hasPrefix($0.path + "/") }) else { aim = nil; return }
            if next.path == path {
                aim = nil
                guard selected.count != 1 || selected.first !== next else { return }
                select([next])
                let row = outline.row(forItem: next)
                if row >= 0, !scroll.contentView.bounds.contains(outline.rect(ofRow: row)) {
                    let box = outline.rect(ofRow: row)
                    outline.scroll(NSPoint(x: 0, y: max(0, box.midY - scroll.contentView.bounds.height / 2)))
                }
                return
            }
            node = next
        }
    }

    // MARK: What the person does

    @objc private func clicked() {
        guard let node = outline.item(atRow: outline.clickedRow) as? Node else { return stopWriting() }
        let mods = NSApp.currentEvent?.modifierFlags ?? []
        guard mods.isDisjoint(with: [.command, .shift]) else { return }
        if node.isFolder { toggle(node) } else { host?.openFile(node.path, isLook: true, isBeside: mods.contains(.option)) }
    }

    @objc private func clickedTwice() {
        guard let node = outline.item(atRow: outline.clickedRow) as? Node else { return }
        if node.isFolder { toggle(node) } else { host?.openFile(node.path, isLook: false, isBeside: false) }
    }

    func toggle(_ node: Node) {
        if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
    }

    private func key(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if let banner {
            if event.keyCode == 36 { banner.choose(0); return true }
            if event.keyCode == 53 { banner.chooseLast(); return true }
        }
        guard let node = selected.first else { return false }
        switch (event.keyCode, mods) {
        case (36, []): if selected.count == 1, node !== root { rename(node) }; return true
        case (49, []): if node.isFolder { toggle(node) } else { host?.openFile(node.path, isLook: true, isBeside: false) }; return true
        case (125, .command): if !node.isFolder { host?.openFile(node.path, isLook: false, isBeside: false) }; return true
        case (51, .command): remove(selected); return true
        case (8, .command): copyFiles(selected); return true
        case (9, .command): pasteFiles(into: node.isFolder ? node : node.parent ?? root!); return true
        default: return false
        }
    }

    /// Keys with ⌘ come here first: true when it was one of the explorer's own.
    func command(_ event: NSEvent) -> Bool {
        if let writing, let editor = writing.field.currentEditor() {
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            // Plain letters are the name itself.
            guard mods.contains(.command), mods.isSubset(of: [.command, .shift]) else { return false }
            if event.charactersIgnoringModifiers?.lowercased() == "z" {
                if mods.contains(.shift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
                return true
            }
            let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() ?? "" {
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "x": #selector(NSText.cut(_:))
            case "a": #selector(NSText.selectAll(_:))
            default: nil
            }
            return action.map { editor.tryToPerform($0, with: nil) } ?? false
        }
        return key(event)
    }

    @objc private func hide() { host?.hideExplorer() }
    @objc func refresh() { stirred([], true) }
    @objc private func fold() {
        guard let root else { return }
        for child in root.children ?? [] where child.isFolder { outline.collapseItem(child, collapseChildren: true) }
        unfolded = unfolded.filter { !$0.hasPrefix(root.path + "/") }
        foldsChanged()
    }

    func takeKeys() {
        // A name is being written: the keyboard is where it must be.
        guard writing == nil else { return }
        if selected.isEmpty, outline.numberOfRows > 0 { outline.selectRowIndexes([min(1, outline.numberOfRows - 1)], byExtendingSelection: false) }
        window?.makeFirstResponder(outline)
    }

    private var here: Node? { selected.first.map { $0.isFolder ? $0 : $0.parent ?? $0 } ?? root }
    @objc private func newFile() { if let here { write(in: here, isFolder: false) } }
    @objc private func newFolder() { if let here { write(in: here, isFolder: true) } }

    private func menu(at row: Int) -> NSMenu? {
        guard let root else { return nil }
        let node = outline.item(atRow: row) as? Node ?? root, folder = node.isFolder ? node : node.parent ?? root
        let many = selected.contains { $0 === node } ? selected : [node]
        let menu = NSMenu()
        func add(_ title: String, _ run: @escaping () -> Void) { menu.addItem(Bar.Item(title: title, run: run)) }
        if !node.isFolder {
            add("Deschide") { self.host?.openFile(node.path, isLook: false, isBeside: false) }
            add("Deschide în cealaltă jumătate") { self.host?.openFile(node.path, isLook: false, isBeside: true) }
            add("Deschide cu aplicația ei") { NSWorkspace.shared.open(URL(fileURLWithPath: node.path)) }
            menu.addItem(.separator())
        }
        add("Fișier nou…") { self.write(in: folder, isFolder: false) }
        add("Folder nou…") { self.write(in: folder, isFolder: true) }
        menu.addItem(.separator())
        add("Arată în Finder") { NSWorkspace.shared.activateFileViewerSelecting(many.map { URL(fileURLWithPath: $0.path) }) }
        add("Copiază") { self.copyFiles(many) }
        if NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { add("Lipește aici") { self.pasteFiles(into: folder) } }
        menu.addItem(.separator())
        add("Copiază calea") { self.copyText(many.map(\.path)) }
        add("Copiază calea din folder") { self.copyText(many.map { $0 === root ? "." : String($0.path.dropFirst(root.path.count + 1)) }) }
        if node !== root {
            menu.addItem(.separator())
            if many.count == 1 { add("Redenumește…") { self.rename(node) } }
            add("Mută la gunoi") { self.remove(many) }
        }
        return menu
    }

    private func copyText(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
    private func copyFiles(_ nodes: [Node]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(nodes.map { URL(fileURLWithPath: $0.path) as NSURL })
    }
    private func pasteFiles(into folder: Node) {
        let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        copy(urls, into: folder)
    }

    /// What is in a chosen folder goes with it.
    static func tops(_ urls: [URL]) -> [URL] {
        let all = Set(urls.map(\.path))
        return urls.filter { one in
            var up = (one.path as NSString).deletingLastPathComponent
            while up.count > 1 { if all.contains(up) { return false }; up = (up as NSString).deletingLastPathComponent }
            return true
        }
    }

    /// Copies files in; one with a name that is taken gets another name.
    func copy(_ urls: [URL], into folder: Node) {
        let path = folder.path, urls = ExplorerView.tops(urls)
        Task {
            let why = await Task.detached(priority: .userInitiated) { () -> String? in
                for url in urls {
                    let name = url.lastPathComponent as NSString
                    var to = "\(path)/\(name)", i = 1
                    // A folder into itself has no end, also by way of a link. A link that is itself copied stays a link.
                    let from = Listing.real(url.deletingLastPathComponent().path) + "/\(name)/"
                    if (Listing.real(path) + "/").hasPrefix(from) { return "Un folder nu poate fi copiat în el însuși." }
                    while FileManager.default.fileExists(atPath: to) {
                        i += 1
                        to = "\(path)/\(name.deletingPathExtension) \(i)" + (name.pathExtension.isEmpty ? "" : ".\(name.pathExtension)")
                    }
                    do { try FileManager.default.copyItem(atPath: url.path, toPath: to) } catch { return error.localizedDescription }
                }
                return nil
            }.value
            if let why { tell("Nu am putut copia: \(why)") }
            read(folder)
            outline.expandItem(folder)
        }
    }

    func remove(_ nodes: [Node]) {
        // What is in a chosen folder goes with it.
        let all = nodes.filter { one in one !== root && !nodes.contains { $0 !== one && one.path.hasPrefix($0.path + "/") } }
        guard !all.isEmpty else { return }
        let isUnsaved = all.contains { host?.isUnsaved(below: $0.path) == true }
        ask((all.count == 1 ? "Mut «\(all[0].name)» la gunoi?" : "Mut \(all.count) la gunoi?") + (isUnsaved ? " Are modificări nesalvate, care se pierd." : ""), [
            ("Mută la gunoi", { [weak self] in
                self?.dismiss()
                NSWorkspace.shared.recycle(all.map { URL(fileURLWithPath: $0.path) }) { done, error in
                    let (done, why) = (done.keys.map(\.path), error?.localizedDescription)
                    Task { @MainActor in
                        guard let self else { return }
                        for one in all where done.contains(one.path) { self.host?.fileGone(one.path) }
                        if let why { self.tell("Nu am putut muta la gunoi: \(why)") }
                        for folder in Set(all.compactMap(\.parent)) { self.read(folder) }
                    }
                }
            }),
            ("Renunță", { [weak self] in self?.dismiss() }),
        ])
    }

    /// Gives a file or folder another place or name.
    func move(_ old: String, to new: String) {
        // Dropped where it already is.
        guard old != new else { return }
        var facts = stat()
        let isSame = Listing.isSame(old, new)
        guard isSame || host?.isUnsaved(below: new) != true else { return tell("«\((new as NSString).lastPathComponent)» e deschis, cu modificări nesalvate. Salvează-l sau închide-l întâi.") }
        guard isSame || lstat(new, &facts) != 0 else { return tell("«\((new as NSString).lastPathComponent)» există deja acolo.") }
        do {
            try FileManager.default.createDirectory(atPath: (new as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            guard Darwin.rename(old, new) == 0 || errno == EXDEV else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            if lstat(old, &facts) == 0, !isSame { try FileManager.default.moveItem(atPath: old, toPath: new) }
        } catch { return tell("Nu am putut muta: \(error.localizedDescription)") }
        unfolded = Set(unfolded.map { $0 == old || $0.hasPrefix(old + "/") ? new + $0.dropFirst(old.count) : $0 })
        foldsChanged()
        host?.fileMoved(old, to: new)
        for path in [old, new] { if let folder = node((path as NSString).deletingLastPathComponent) { read(folder) } }
        aim = new
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.reveal(self?.aim ?? new) }
    }

    func node(_ path: String) -> Node? {
        guard var node = root else { return nil }
        while node.path != path {
            guard let next = node.children?.first(where: { path == $0.path || $0.isFolder && path.hasPrefix($0.path + "/") }) else { return nil }
            node = next
        }
        return node
    }

    // MARK: Writing a name

    private func rename(_ node: Node) {
        guard node !== root, let folder = node.parent else { return }
        startWriting(node, in: folder, isFolder: node.isFolder)
    }

    func write(in folder: Node, isFolder: Bool) {
        guard folder.children != nil else { return read(folder) { [weak self] in self?.write(in: folder, isFolder: isFolder) } }
        outline.expandItem(folder)
        startWriting(nil, in: folder, isFolder: isFolder)
    }

    private func startWriting(_ node: Node?, in folder: Node, isFolder: Bool) {
        stopWriting()
        let field = NSTextField(string: node?.name ?? "")
        field.font = .systemFont(ofSize: 13)
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = true
        field.backgroundColor = look.active
        field.textColor = look.on
        field.placeholderString = isFolder ? "Numele folderului" : "Numele fișierului"
        field.wantsLayer = true
        field.layer?.borderWidth = 1
        field.layer?.borderColor = look.accent.cgColor
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        writing = (field, node, folder, isFolder)
        outline.addSubview(field)
        if let node, let cell = cell(outline.row(forItem: node)) { fill(cell, 0) }
        placeWriting()
        let row = outline.row(forItem: node ?? folder)
        if row >= 0 { outline.scrollRowToVisible(row) }
        // The field for something new stands one row lower, also below the last one.
        if node == nil { scroll.contentInsets.bottom = 24 }
        outline.scrollToVisible(field.frame)
        window?.makeKey()
        window?.makeFirstResponder(field)
        // The name without its ending, as in an editor.
        let name = (node?.name ?? "") as NSString
        let stem = isFolder || name.hasPrefix(".") ? name.length : (name.deletingPathExtension as NSString).length
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: stem)
    }

    private func placeWriting() {
        guard let writing else { return }
        let row = outline.row(forItem: writing.node ?? writing.folder)
        guard row >= 0 else { return }
        let box = outline.rect(ofRow: row), level = outline.level(forRow: row) + (writing.node == nil ? 1 : 0)
        // Something new: over the first row of its folder, which waits below.
        let x = CellView.indent(level) + 34, y = writing.node == nil ? box.maxY : box.minY
        writing.field.frame = NSRect(x: x, y: y + 1, width: max(60, outline.bounds.width - x - 8), height: 20)
    }

    private func stopWriting() {
        guard let old = writing else { return }
        writing = nil
        scroll.contentInsets.bottom = 0
        old.field.delegate = nil
        old.field.removeFromSuperview()
        if let node = old.node, let cell = cell(outline.row(forItem: node)) { fill(cell, 0) }
        if window?.isKeyWindow == true { window?.makeFirstResponder(outline) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool {
        if action == #selector(NSResponder.cancelOperation(_:)) { dismiss(); stopWriting(); return true }
        if action == #selector(NSResponder.insertNewline(_:)) { finishWriting(); return true }
        return false
    }

    func controlTextDidChange(_ note: Notification) {
        guard let writing else { return }
        let why = writing.field.stringValue.isEmpty ? nil : Listing.objection(writing.field.stringValue, in: writing.folder.path, old: writing.node?.name)
        writing.field.layer?.borderColor = (why == nil ? look.accent : NSColor.hex(0xe4676b)).cgColor
        writing.field.toolTip = why
    }

    /// The person clicked elsewhere: a good name counts, as in an editor.
    func controlTextDidEndEditing(_ note: Notification) {
        guard let writing, note.object as? NSTextField === writing.field else { return }
        let name = writing.field.stringValue
        if name.isEmpty || Listing.objection(name, in: writing.folder.path, old: writing.node?.name) != nil { stopWriting() } else { finishWriting() }
    }

    /// The person went on in the chat or in a file: a good name counts there too, but nothing calls them back.
    func leaveName() {
        guard let field = writing?.field else { return }
        isLeaving = true
        controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        isLeaving = false
    }
    private var isLeaving = false

    private func finishWriting() {
        guard let writing else { return }
        let name = writing.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), folder = writing.folder
        if name.isEmpty || name == writing.node?.name { return stopWriting() }
        if let why = Listing.objection(name, in: folder.path, old: writing.node?.name) { return tell(why) }
        let path = "\(folder.path)/\(name)", (node, isFolder) = (writing.node, writing.isFolder)
        let opens = !isFolder && !isLeaving
        dismiss()
        stopWriting()
        if let node { return move(node.path, to: path) }
        do {
            // «a/b.md» makes the folder too, as in an editor.
            try FileManager.default.createDirectory(atPath: isFolder ? path : (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if !isFolder { try Data().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting) }
        } catch { return tell("Nu am putut face «\(name)»: \(error.localizedDescription)") }
        read(folder) { [weak self] in
            self?.reveal(path)
            if opens { self?.host?.openFile(path, isLook: false, isBeside: false) }
        }
    }

    // MARK: Questions

    func ask(_ words: String, _ choices: [(String, () -> Void)]) {
        dismiss()
        let new = Banner(words, look: look, choices)
        banner = new
        addSubview(new)
        needsLayout = true
    }
    func tell(_ words: String) { ask(words, [("Am înțeles", { [weak self] in self?.dismiss() })]) }
    func dismiss() { banner?.removeFromSuperview(); banner = nil; needsLayout = true }

    // MARK: Dragging

    func outlineView(_ view: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? Node, node !== root else { return nil }
        return URL(fileURLWithPath: node.path) as NSURL
    }

    private func folder(for item: Any?) -> Node? { (item as? Node).map { $0.isFolder ? $0 : $0.parent ?? $0 } ?? root }

    func outlineView(_ view: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let folder = folder(for: item) else { return [] }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty, !urls.contains(where: { (folder.path + "/").hasPrefix($0.path + "/") }) else { return [] }
        view.setDropItem(folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        let isOwn = info.draggingSource as? NSOutlineView === outline
        if isOwn, !NSEvent.modifierFlags.contains(.option) { return urls.allSatisfy { $0.deletingLastPathComponent().path == folder.path } ? [] : .move }
        return .copy
    }

    func outlineView(_ view: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let folder = folder(for: item) else { return false }
        let urls = ExplorerView.tops(info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
        let isOwn = info.draggingSource as? NSOutlineView === outline && !NSEvent.modifierFlags.contains(.option)
        guard isOwn else { copy(urls, into: folder); return true }
        let what = urls.count == 1 ? "«\(urls[0].lastPathComponent)»" : "\(urls.count) fișiere"
        ask("Mut \(what) în «\(folder.name)»?", [
            ("Mută", { [weak self] in
                self?.dismiss()
                for url in urls { self?.move(url.path, to: "\(folder.path)/\(url.lastPathComponent)") }
            }),
            ("Renunță", { [weak self] in self?.dismiss() }),
        ])
        return true
    }
}
