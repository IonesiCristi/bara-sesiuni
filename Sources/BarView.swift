import AppKit

struct Look: Equatable {
    /// `strip` is the app's list of sessions, `active` its chat and its title row.
    var strip, active, hover, line, on, off, dim, accent, unread: NSColor

    // The app's own colours, from its style file and from a picture of its window: the bar must not stand out from it.
    static let dark = Look(strip: .hex(0x1f1f1f), active: .hex(0x191919), hover: .hex(0x242424), line: .hex(0x2c2c2c),
                           on: .hex(0xf5f4ef), off: .hex(0xa8a6a0), dim: .hex(0x75736d), accent: .hex(0xd97757), unread: .hex(0x4a90f0))
    static let light = Look(strip: .hex(0xfafafa), active: .hex(0xffffff), hover: .hex(0xf4f4f4), line: .hex(0xe3e3e3),
                            on: .hex(0x1f1e1d), off: .hex(0x6b6962), dim: .hex(0x9b988f), accent: .hex(0xc6613f), unread: .hex(0x2f6fdb))
}

extension NSColor {
    static func hex(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

@MainActor protocol BarDelegate: AnyObject {
    func open(_ id: String)
    func openNew()
    func close(_ id: String)
    func reorder(_ ids: [String])
    /// Side by side with the tab next to it, or back to one view.
    func toggleSplit()
    /// Moves the half where the person works; false with one view.
    func moveHalf(_ side: Side) -> Bool
    /// A tab is held over the tabs of a group, or wherever the mouse is when `group` is nil. Nothing is held when `tab` is nil.
    func dragging(_ tab: Tab?, over group: Int?)
    /// `ids` is the new order when it was dropped among tabs.
    func drop(_ id: String, on group: Int?, order ids: [String]?)
    /// Side by side with what is on screen.
    func openBeside(_ id: String)
    /// The person takes the window by the bar, holds it, and lets it go. False when that cannot be.
    /// `from`: where the mouse went down, on the screen.
    func grab(_ pull: Pull, from: NSPoint) -> Bool
    func pull()
    func letGoOfWindow()
    /// A double click on an empty place.
    func fillScreen()
    /// A click on the empty place above a half; nil beside the halves.
    func pick(_ group: Int?)
    func toggleExplorer()
    /// A double click on the tab of a file: it stays when the next one is looked at.
    func pin(_ id: String)
    /// Files from the explorer or the Finder were dropped above a half.
    func openFiles(_ paths: [String], in group: Int)
    func menu(for id: String?) -> NSMenu
}

/// What the bar shows.
struct Strip: Equatable {
    /// The tabs above each half.
    var groups: [[Tab]] = [[]]
    /// Where each half begins, in the bar's own points.
    var starts: [CGFloat] = [0]
    /// What is on screen.
    var shown: Set<String> = []
    var current: String?
    var isSplit = false
    /// The half where the person works: the buttons stand above it.
    var active: Int?
    var isExplorerOpen = false
    /// The app's own buttons show at the end of that half.
    var hasOwn = false
    /// The app still builds the halves: its buttons come when it is done.
    var isMoving = false
}

final class BarView: NSView {
    weak var delegate: BarDelegate?
    var look = Look.dark { didSet { if look != oldValue { needsDisplay = true } } }
    /// The window touches the menu bar.
    var isUnderMenu = false
    var strip = Strip() {
        didSet {
            guard strip != oldValue else { return }
            if let one = held, !tabs.contains(where: { $0.id == one.tab.id }) { letGo() }
            let isOther = strip.groups.map { $0.map(\.id) } != oldValue.groups.map { $0.map(\.id) }, from = place
            if isOther || strip.active != oldValue.active { setOff() }
            defer { if isOther || strip.active != oldValue.active { sendOver(from) } }
            let isSame = strip.current == oldValue.current && strip.starts == oldValue.starts && strip.shown == oldValue.shown && strip.active == oldValue.active
            // With another number of halves every group stands elsewhere, and its shown tab may be out of sight.
            strip.groups.count != oldValue.groups.count ? showAll() : isSame ? arrange() : showCurrent()
        }
    }
    var tabs: [Tab] { strip.groups.flatMap { $0 } }
    var current: String? { strip.current }
    var note: String? { didSet { needsDisplay = true } }
    /// What a click on the note does.
    var onNote: (() -> Void)?
    private var noteBox = NSRect.zero
    private var isOnNote = false
    var spin: CGFloat = 0 {
        didSet {
            // Only the turning marks are drawn anew.
            for one in place.tabs where one.tab.state == .working {
                let frame = one.frame.intersection(place.rooms[one.group])
                if !frame.isEmpty { setNeedsDisplay(NSRect(x: one.frame.minX + 8, y: 6, width: 20, height: bounds.height - 12).intersection(frame)) }
            }
        }
    }

    private(set) var place = Layout(groups: [[]], size: .zero) { _ in 0 }
    /// By group.
    private var scroll: [CGFloat] = []
    private var pressed: Hit?
    /// AppKit does not keep the texts of its tooltips alive.
    private var hints: [NSString] = []
    private var hover: Hit?
    /// The pointer the bar has set, and when.
    private var pointer: (cursor: NSCursor, at: TimeInterval)?
    private(set) var pointers = 0
    /// The window is in the person's hand: `isMoving` once the mouse has really gone somewhere.
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }
    /// The last click landed on an empty place: only then is the next one a double click there. The first may close a tab
    /// or move the buttons, so that something else stands under the mouse.
    private var wasFree: Bool { first == nil }
    /// What the first click of a double click hit.
    private var first: Hit?
    private var hand: (pull: Pull, from: NSPoint, isMoving: Bool)?
    private var held: (tab: Tab, from: CGFloat, x: CGFloat, isMoving: Bool, isOut: Bool)?

    static let font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
    static let mark = NSBezierPath(svg: claudeMark, box: 100)

    var isSplit: Bool { strip.isSplit }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func setFrameSize(_ size: NSSize) {
        let isOther = size.width != frame.width
        super.setFrameSize(size)
        if isOther, !drawn.isEmpty { rest(); drawn = [:] }
        isOther ? showCurrent() : arrange()
    }

    private func layout(of groups: [[Tab]]) -> Layout {
        // On whole pixels, as the app draws its own lines.
        let starts = strip.starts.count == groups.count ? strip.starts : groups.indices.map { bounds.width * CGFloat($0) / CGFloat(groups.count) }, fine = window?.backingScaleFactor ?? 2
        var next = Layout(groups: groups, starts: starts.map { ($0 * fine).rounded() / fine }, active: strip.active, lead: Layout.lead, own: strip.hasOwn ? Seat.own : 0, past: Seat.corner, size: bounds.size, scroll: scroll, measure: BarView.width)
        next.addFiles(bounds.size)
        return next
    }

    /// The order of all tabs when the held one is let go at `x` among the tabs of `group`.
    private func order(_ id: String, at x: CGFloat, in group: Int) -> [String] { place.order(tabs.map(\.id), dropping: id, at: x, in: group) }

    private func arrange() {
        place = layout(of: strip.groups)
        scroll = place.furthest.enumerated().map { min(max(0, scroll.indices.contains($0) ? scroll[$0] : 0), $1) }
        removeAllToolTips()
        hints = []
        func tip(_ text: String, _ rect: NSRect) {
            let text = text as NSString
            hints.append(text)
            addToolTip(rect, owner: text, userData: nil)
        }
        for one in place.tabs where one.frame.intersects(place.rooms[one.group]) {
            tip(one.tab.title, one.frame.intersection(place.rooms[one.group]))
        }
        for one in place.actions { tip(one.action.hint(isSplit: isSplit), one.frame) }
        needsDisplay = true
    }

    private func showCurrent() {
        arrange()
        if let current, let group = place.tabs.first(where: { $0.tab.id == current })?.group, let to = place.scroll(toShow: current, from: scroll[group]), to.by != scroll[group] {
            scroll[group] = to.by
            arrange()
        }
    }

    private func showAll() {
        arrange()
        for id in strip.shown {
            if let group = place.tabs.first(where: { $0.tab.id == id })?.group, let to = place.scroll(toShow: id, from: scroll[group]) { scroll[group] = to.by; arrange() }
        }
        showCurrent()
    }

    /// Asked for at each step of a drag.
    private static var widths: [String: CGFloat] = [:]
    static func width(_ text: String) -> CGFloat {
        if let known = widths[text] { return known }
        if widths.count > 400 { widths = [:] }
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        widths[text] = width
        return width
    }

    // MARK: Sliding

    struct Spot: Equatable { var x: CGFloat; var width: CGFloat; var alpha: CGFloat }
    /// Tabs slide to their places when their order or their halves change.
    var slides = false
    /// Where each tab is drawn on its way; empty at rest. What a click hits is always the place where it goes.
    private(set) var drawn: [String: Spot] = [:]
    /// Those that go to another half: over all others.
    private var flying: Set<String> = []
    /// The buttons come up softly above another half.
    private var ink: CGFloat = 1
    private var link: CADisplayLink?
    private var lastStep: CFTimeInterval = 0
    var isDragging: Bool { held?.isMoving == true }
    private var isSliding = false
    /// The tests take the steps themselves.
    var isByHand = false, isSeenByHand = true

    /// From where the tabs are drawn now.
    private func setOff() {
        // Nobody sees it: all is in its place at once.
        guard slides, isByHand ? isSeenByHand : window?.isVisible == true else { if isSliding || !drawn.isEmpty { rest(); drawn = [:] }; return }
        isSliding = true
        for one in place.tabs where drawn[one.tab.id] == nil { drawn[one.tab.id] = Spot(x: one.frame.minX, width: one.frame.width, alpha: 1) }
        guard link == nil, !isByHand else { return }
        lastStep = 0
        link = displayLink(target: self, selector: #selector(frameCame))
        link?.add(to: .main, forMode: .common)
    }

    private func sendOver(_ old: Layout) {
        guard isSliding else { return }
        let ids = Set(place.tabs.map(\.tab.id))
        for one in place.tabs where drawn[one.tab.id] == nil {
            // The same tab under another name: a new session after its first message, the next file that is only looked at.
            let was = old.tabs.first { !ids.contains($0.tab.id) && $0.group == one.group && abs($0.frame.minX - one.frame.minX) < 1 }
            drawn[one.tab.id] = was.flatMap { drawn[$0.tab.id] } ?? Spot(x: one.frame.minX, width: one.frame.width, alpha: 0)
        }
        for one in place.tabs { if let was = old.tabs.first(where: { $0.tab.id == one.tab.id }), abs(old.rooms[was.group].minX - place.rooms[one.group].minX) > 1 { flying.insert(one.tab.id) } }
        if let a = old.actions.first?.frame.minX, let b = place.actions.first?.frame.minX, abs(a - b) > 1 { ink = 0 }
    }

    @objc private func frameCame(_ link: CADisplayLink) {
        let time = lastStep == 0 ? link.duration : link.targetTimestamp - lastStep
        lastStep = link.targetTimestamp
        slide(min(max(time, 0.001), 0.05))
    }

    /// The nearer, the slower: each step takes the same part of the way that is left, also when the place changes on the way.
    func slide(_ seconds: Double) {
        guard isSliding else { return }
        let part = 1 - exp(-seconds / 0.05), mine = isDragging && held?.isOut == false ? held?.tab.id : nil
        var next: [String: Spot] = [:], isThere = true
        for one in aim().tabs {
            let id = one.tab.id, to = Spot(x: one.frame.minX, width: one.frame.width, alpha: 1)
            var at = drawn[id] ?? Spot(x: to.x, width: to.width, alpha: 0)
            if id != mine {
                at.x += (to.x - at.x) * part; at.width += (to.width - at.width) * part; at.alpha += (1 - at.alpha) * part
                if abs(at.x - to.x) < 0.3, abs(at.width - to.width) < 0.3, at.alpha > 0.98 { at = to } else { isThere = false }
            }
            next[id] = at
        }
        drawn = next
        ink = ink > 0.98 ? 1 : ink + (1 - ink) * part
        needsDisplay = true
        if isThere, ink == 1 { rest() }
    }

    private func rest() {
        link?.invalidate()
        link = nil
        isSliding = false
        flying = []
        ink = 1
        // In the person's hand the others stand where they would be after the drop: from there they go on.
        if !isDragging { drawn = [:] }
        needsDisplay = true
    }

    /// Where the tabs go: inside its own group, the others stand where they will be after the drop.
    private func aim() -> Layout {
        guard isDragging, let held, !held.isOut, let home = place.tabs.first(where: { $0.tab.id == held.tab.id }), place.group(at: held.x) == home.group else { return place }
        return layout(of: strip.groups.map { list in order(held.tab.id, at: held.x, in: home.group).compactMap { id in list.first { $0.id == id } } })
    }

    private func spot(_ one: Layout.Placed) -> (frame: NSRect, alpha: CGFloat) {
        guard let at = drawn[one.tab.id] else { return (one.frame, 1) }
        return (NSRect(x: at.x, y: one.frame.minY, width: at.width, height: one.frame.height), at.alpha)
    }

    private func faint(_ alpha: CGFloat, _ draw: () -> Void) {
        guard alpha < 1, let context = NSGraphicsContext.current?.cgContext else { return draw() }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// The held tab as a picture of its own, and where the mouse holds it.
    func heldPicture() -> (picture: NSImage, grip: NSPoint)? {
        guard let held, let home = place.tabs.first(where: { $0.tab.id == held.tab.id }) else { return nil }
        let size = NSSize(width: home.frame.width, height: 36), tab = held.tab
        let image = NSImage(size: size, flipped: true) { [weak self] rect in
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).addClip()
            self?.draw(tab, in: rect, isLifted: true, canClose: false)
            return true
        }
        return (image, NSPoint(x: min(max(8, held.from - home.frame.minX), size.width - 8), y: size.height / 2))
    }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        look.active.setFill()
        bounds.fill()

        let moving = held?.isMoving == true ? held : nil
        let home = moving.flatMap { now in place.tabs.first { $0.tab.id == now.tab.id } }
        let over = moving.flatMap { $0.isOut ? nil : place.group(at: $0.x) }
        let now = aim()
        func draw(_ one: Layout.Placed) {
            let (frame, alpha) = spot(one)
            guard frame.intersects(dirty) else { return }
            // Out of the bar it is in the person's hand; here its place waits for it.
            faint(one.tab.id == moving?.tab.id ? 0.35 : alpha) { self.draw(one.tab, in: frame, isLifted: false, canClose: now.canClose(one)) }
        }
        for (g, room) in now.rooms.enumerated() {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: room).addClip()
            for one in now.tabs where one.group == g && (one.tab.id != moving?.tab.id || moving!.isOut) && !flying.contains(one.tab.id) { draw(one) }
            NSGraphicsContext.restoreGraphicsState()
            drawCuts(of: now, group: g)
            // Between two halves right over the app's own line, which goes on under the bar; and before the very first tab.
            look.line.setFill()
            NSRect(x: g > 0 ? room.minX : room.minX - 1, y: 0, width: 1, height: bounds.height).fill()
        }
        for one in now.tabs where flying.contains(one.tab.id) && one.tab.id != moving?.tab.id { draw(one) }
        if let gap = place.gap, !strip.isMoving, shut.map(gap.contains) != true {
            NSColor.clear.setFill()
            gap.fill(using: .copy)
        }
        if let moving, let home, let over, over != home.group {
            // Where it comes in among the tabs of the other half.
            look.accent.setFill()
            NSRect(x: place.gap(for: moving.tab.id, at: moving.x, in: over), y: 4, width: 2, height: bounds.height - 8).fill()
        }
        if let moving, let home, !moving.isOut {
            self.draw(moving.tab, in: NSRect(x: lifted(moving), y: 0, width: home.frame.width, height: bounds.height), isLifted: true)
        }

        for one in place.actions where one.frame.intersects(dirty) { faint(one.action == .files ? 1 : ink) { self.draw(one.action, in: one.frame) } }
        if let note { drawNote(note) }
    }

    /// A soft edge where more tabs wait past the end of a group.
    private func drawCuts(of place: Layout, group g: Int) {
        let (room, at) = (place.rooms[g], scroll.indices.contains(g) ? scroll[g] : 0)
        guard place.furthest[g] > 0, room.width > 60 else { return }
        for (isCut, x, angle) in [(at > 0.5, room.minX, CGFloat(0)), (at < place.furthest[g] - 0.5, room.maxX - 14, CGFloat(180))] where isCut {
            NSGradient(starting: look.active, ending: look.active.withAlphaComponent(0))?.draw(in: NSRect(x: x, y: 2, width: 14, height: bounds.height - 2), angle: angle)
        }
    }

    private func draw(_ tab: Tab, in frame: NSRect, isLifted: Bool, canClose: Bool = true) {
        let isOn = tab.id == current || isSplit && strip.shown.contains(tab.id)
        let isFocused = tab.id == current
        let isHover = isLifted || (held == nil && (hover == .tab(tab.id) || hover == .close(tab.id)))
        (isHover && !isOn ? look.hover : look.active).setFill()
        frame.fill()
        look.line.setFill()
        NSRect(x: frame.maxX - 1, y: 0, width: 1, height: frame.height).fill()
        if isOn {
            // Both halves show a session; the brighter line is where the person types.
            (isFocused ? look.accent : look.accent.withAlphaComponent(0.4)).setFill()
            NSRect(x: frame.minX, y: 0, width: frame.width - 1, height: 2).fill()
        }

        let middle = frame.midY + 0.5
        if let file = tab.file { FileIcon.draw(file.name, in: NSRect(x: frame.minX + 10, y: middle - 8, width: 16, height: 16), fraction: isOn || isHover ? 1 : 0.75) } else { switch tab.state {
        case .working: drawMark(at: NSPoint(x: frame.minX + 18, y: middle), size: 13, color: look.accent, turn: spin)
        case .unread:
            look.unread.setFill()
            NSBezierPath(ovalIn: NSRect(x: frame.minX + 14.5, y: middle - 3.5, width: 7, height: 7)).fill()
        case .idle: drawMark(at: NSPoint(x: frame.minX + 18, y: middle), size: 13, color: isOn ? look.accent : look.dim)
        } }

        let room = frame.width - 32 - (isOn || isHover ? Layout.closeRoom : 12)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        var how: [NSAttributedString.Key: Any] = [.font: BarView.font, .foregroundColor: isOn || isHover ? look.on : look.off, .paragraphStyle: style]
        if tab.file?.isPreview == true { how[.obliqueness] = 0.18 }
        if tab.file?.isGone == true { how[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let text = NSAttributedString(string: tab.title, attributes: how)
        text.draw(with: NSRect(x: frame.minX + 32, y: middle - 8, width: max(10, room), height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

        if tab.file?.isDirty == true, hover != .close(tab.id) {
            // Not saved: a dot, and the × only under the mouse.
            (isOn || isHover ? look.on : look.off).setFill()
            NSBezierPath(ovalIn: NSRect(x: frame.maxX - 20, y: middle - 4, width: 8, height: 8)).fill()
        } else if canClose, isOn || isHover {
            let box = NSRect(x: frame.maxX - 25, y: middle - 9, width: 18, height: 18)
            if hover == .close(tab.id) {
                look.line.setFill()
                NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
            }
            let cross = NSBezierPath()
            let r = box.insetBy(dx: 5.5, dy: 5.5)
            cross.move(to: r.origin); cross.line(to: NSPoint(x: r.maxX, y: r.maxY))
            cross.move(to: NSPoint(x: r.maxX, y: r.minY)); cross.line(to: NSPoint(x: r.minX, y: r.maxY))
            stroke(cross, hover == .close(tab.id) ? look.on : look.off)
        }
    }

    private func draw(_ action: Action, in frame: NSRect) {
        let isHover = hover == .action(action)
        if isHover {
            look.line.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
        }
        let ink = isHover ? look.on : look.off
        let c = NSPoint(x: frame.midX, y: frame.midY)
        switch action {
        case .new: drawMark(at: c, size: 15, color: look.accent)
        case .files:
            // Two sheets, one behind the other.
            let path = NSBezierPath()
            path.move(to: NSPoint(x: c.x - 3, y: c.y - 7)); path.line(to: NSPoint(x: c.x + 3, y: c.y - 7)); path.line(to: NSPoint(x: c.x + 6.5, y: c.y - 3.5))
            path.line(to: NSPoint(x: c.x + 6.5, y: c.y + 3.5)); path.line(to: NSPoint(x: c.x - 3, y: c.y + 3.5)); path.close()
            path.move(to: NSPoint(x: c.x - 3, y: c.y - 3.5)); path.line(to: NSPoint(x: c.x - 6.5, y: c.y - 3.5)); path.line(to: NSPoint(x: c.x - 6.5, y: c.y + 7))
            path.line(to: NSPoint(x: c.x + 3, y: c.y + 7)); path.line(to: NSPoint(x: c.x + 3, y: c.y + 3.5))
            stroke(path, strip.isExplorerOpen ? look.accent : ink)
        case .beside:
            let box = NSRect(x: c.x - 6.5, y: c.y - 6, width: 13, height: 12)
            let path = NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2)
            if !isSplit { path.move(to: NSPoint(x: c.x, y: box.minY)); path.line(to: NSPoint(x: c.x, y: box.maxY)) }
            stroke(path, isSplit ? look.accent : ink)
        case .left, .right:
            let way: CGFloat = action == .left ? -1 : 1
            let path = NSBezierPath()
            path.move(to: NSPoint(x: c.x - 6 * way, y: c.y)); path.line(to: NSPoint(x: c.x + 6 * way, y: c.y))
            path.move(to: NSPoint(x: c.x + 2 * way, y: c.y - 4)); path.line(to: NSPoint(x: c.x + 6 * way, y: c.y)); path.line(to: NSPoint(x: c.x + 2 * way, y: c.y + 4))
            stroke(path, ink)
        }
    }

    private func drawNote(_ note: String) {
        let width = BarView.width(note) + 24
        let box = NSRect(x: max(8, place.rooms.last!.maxX - width - 6), y: (bounds.height - 26) / 2, width: width, height: 26)
        noteBox = box
        (onNote == nil ? look.line : look.accent).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        (note as NSString).draw(at: NSPoint(x: box.minX + 12, y: box.midY - 8), withAttributes: [.font: BarView.font, .foregroundColor: onNote == nil ? look.on : NSColor.white])
    }

    private func stroke(_ path: NSBezierPath, _ color: NSColor) {
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawMark(at c: NSPoint, size: CGFloat, color: NSColor, turn: CGFloat = 0) {
        let path = BarView.mark.copy() as! NSBezierPath
        var move = AffineTransform(translationByX: c.x, byY: c.y)
        move.rotate(byDegrees: turn)
        move.scale(size / 100)
        move.translate(x: -50, y: -50)
        path.transform(using: move)
        color.setFill()
        path.fill()
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // Not those of the tooltips.
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private func point(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    private func hover(_ next: Hit?) {
        if next != hover { hover = next; needsDisplay = true }
    }

    /// Comes only with no button pressed: a tab that is still held then was let go where nobody told.
    override func mouseMoved(with event: NSEvent) {
        letGo()
        // There the app itself says how the pointer looks.
        if let gap = place.gap, gap.contains(point(event)), !(note != nil && noteBox.contains(point(event))) { hover(nil); pointer = nil; return }
        let hit = place.hit(point(event))
        hover(hit)
        point(pull(at: point(event), hit) == .top ? .resizeUpDown : .arrow, at: event.timestamp)
    }

    /// macOS draws the pointer anew each time it is set, which costs far more than all the rest of a mouse move. So only
    /// when it changes, and now and then in case the app below has set its own.
    private func point(_ next: NSCursor, at time: TimeInterval) {
        if let pointer, pointer.cursor === next, abs(time - pointer.at) < 0.5 { return }
        pointer = (next, time)
        pointers += 1
        next.set()
    }

    override func mouseEntered(with event: NSEvent) { pointer = nil }

    override func mouseExited(with event: NSEvent) {
        hover(nil)
        // The app under the mouse sets its own when it is in front; else nobody would take the resize arrow away.
        if hand == nil { NSCursor.arrow.set() }
        pointer = nil
    }

    private func pull(at p: NSPoint, _ hit: Hit?) -> Pull? {
        Pull.at(p, isUnderMenu: isUnderMenu, isFree: hit == nil)
    }

    private func letGo() {
        if hand?.isMoving == true { delegate?.letGoOfWindow() }
        hand = nil
        guard held != nil else { return }
        (held, pressed) = (nil, nil)
        delegate?.dragging(nil, over: nil)
        setOff()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        letGo()
        if note != nil, noteBox.contains(p) {
            isOnNote = true
            if let onNote { onNote() } else { note = nil }
            return
        }
        pressed = place.hit(p)
        if event.clickCount == 1 { first = pressed } else {
            // Something else may stand there now. A tab stays the one that was meant, also when the row has moved; × after ×
            // closes the next one; all else must be the same thing.
            switch (first, pressed) {
            case (.tab(let id)?, _): pressed = tabs.contains { $0.id == id } ? first : nil
            case (.close?, .close?): break
            default: if pressed != first { pressed = nil }
            }
        }
        if let pull = pull(at: p, pressed) {
            // On the screen, not on the bar: the bar moves along.
            hand = (pull, mouse(), false)
            return
        }
        if case .tab(let id)? = pressed, let tab = tabs.first(where: { $0.id == id }) {
            held = (tab, p.x, p.x, false, false)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let hand {
            let at = mouse()
            if !hand.isMoving {
                guard hypot(at.x - hand.from.x, at.y - hand.from.y) > 3 else { return }
                guard delegate?.grab(hand.pull, from: hand.from) == true else { self.hand = nil; pressed = nil; return }
                self.hand?.isMoving = true
            }
            delegate?.pull()
            return
        }
        guard var now = held else { return }
        let p = point(event)
        now.x = p.x
        now.isMoving = now.isMoving || hypot(p.x - now.from, p.y - bounds.midY) > 5 && (abs(p.x - now.from) > 5 || !bounds.contains(p))
        now.isOut = now.isMoving && !bounds.insetBy(dx: -20, dy: -12).contains(p)
        held = now
        if now.isMoving { setOff(); if !now.isOut { drawn[now.tab.id]?.x = lifted(now) } }
        delegate?.dragging(now.isMoving && column(of: now) != .some(-1) ? now.tab : nil, over: now.isOut ? nil : place.group(at: p.x))
        needsDisplay = true
    }

    /// Where a tab in the person's hand is drawn.
    private func lifted(_ now: (tab: Tab, from: CGFloat, x: CGFloat, isMoving: Bool, isOut: Bool)) -> CGFloat {
        guard let home = place.tabs.first(where: { $0.tab.id == now.tab.id }) else { return now.x }
        return min(max(0, home.frame.minX + now.x - now.from), max(0, place.rooms.last!.maxX - home.frame.width))
    }

    /// The half a held tab is over; nil outside the bar, -1 above its own.
    private func column(of now: (tab: Tab, from: CGFloat, x: CGFloat, isMoving: Bool, isOut: Bool)) -> Int? {
        if now.isOut { return nil }
        let group = place.group(at: now.x)
        return group == place.tabs.first { $0.tab.id == now.tab.id }?.group ? -1 : group
    }

    /// A click can bring the opening right under the mouse. The second one of a double click would then press the app's
    /// button there, so for that long the opening stays shut.
    private(set) var shut: NSPoint?
    private var shutCount = 0
    private func shut(at p: NSPoint) {
        shut = p
        shutCount += 1
        let mine = shutCount
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval) { [weak self] in
            guard let self, mine == shutCount else { return }
            shut = nil
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = point(event)
        shut(at: p)
        defer { needsDisplay = true }
        // That click was for the note, not for the tab under it.
        if isOnNote { isOnNote = false; return }
        if let hand {
            self.hand = nil
            if hand.isMoving {
                pressed = nil
                delegate?.letGoOfWindow()
                // It left the bar during the pull, when nobody took the resize arrow away.
                if !bounds.contains(p) { NSCursor.arrow.set(); pointer = nil }
                return
            }
            if pressed == nil {
                if event.clickCount == 2 { if wasFree { delegate?.fillScreen() } } else if event.clickCount < 2 { delegate?.pick(p.x < place.rooms[0].minX ? nil : place.group(at: p.x)) }
                return
            }
        }
        guard let now = held else {
            // Only what was pressed and let go on the same spot.
            if let hit = place.hit(p), hit == pressed { press(hit) }
            pressed = nil
            return
        }
        held = nil
        delegate?.dragging(nil, over: nil)
        // From the hand to its place.
        if now.isMoving { setOff() }
        if now.isMoving {
            let group = column(of: now)
            if group == -1 {
                delegate?.reorder(order(now.tab.id, at: now.x, in: place.group(at: now.x)))
            } else {
                delegate?.drop(now.tab.id, on: group, order: group.map { order(now.tab.id, at: now.x, in: $0) })
            }
        } else if event.modifierFlags.contains(.option), !strip.shown.contains(now.tab.id) {
            delegate?.openBeside(now.tab.id)
        } else if event.clickCount == 2, now.tab.file != nil {
            delegate?.pin(now.tab.id)
        } else {
            delegate?.open(now.tab.id)
        }
    }

    func press(_ hit: Hit) {
        switch hit {
        case .tab(let id): delegate?.open(id)
        case .close(let id): delegate?.close(id)
        case .action(.new): delegate?.openNew()
        case .action(.files): delegate?.toggleExplorer()
        case .action(.beside): delegate?.toggleSplit()
        case .action(.left) where delegate?.moveHalf(.left) == true: break
        case .action(.right) where delegate?.moveHalf(.right) == true: break
        case .action(.left): if let current { delegate?.reorder(nudge(tabs.map(\.id), current, by: -1)); showCurrent() }
        case .action(.right): if let current { delegate?.reorder(nudge(tabs.map(\.id), current, by: 1)); showCurrent() }
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        // The wheel, not the side buttons.
        guard event.buttonNumber == 2, !(note != nil && noteBox.contains(point(event))) else { return }
        switch place.hit(point(event)) {
        case .tab(let id)?, .close(let id)?: delegate?.close(id)
        default: break
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let by = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        let group = place.group(at: point(event).x)
        guard scroll.indices.contains(group) else { return }
        scroll[group] = min(max(0, scroll[group] - by), place.furthest[group])
        arrange()
    }

    // MARK: Files dropped on the bar

    private func files(_ info: NSDraggingInfo) -> [String] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { !$0.hasDirectoryPath }.map(\.path)
    }
    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { files(info).isEmpty ? [] : .copy }
    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { files(info).isEmpty ? [] : .copy }
    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let all = files(info)
        delegate?.openFiles(all, in: place.group(at: convert(info.draggingLocation, from: nil).x))
        return !all.isEmpty
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        switch place.hit(point(event)) {
        case .tab(let id)?, .close(let id)?: delegate?.menu(for: id)
        default: delegate?.menu(for: nil)
        }
    }
}

/// Claude's mark, as the app itself draws it.
let claudeMark = "m19.6 66.5 19.7-11 .3-1-.3-.5h-1l-3.3-.2-11.2-.3L14 53l-9.5-.5-2.4-.5L0 49l.2-1.5 2-1.3 2.9.2 6.3.5 9.5.6 6.9.4L38 49.1h1.6l.2-.7-.5-.4-.4-.4L29 41l-10.6-7-5.6-4.1-3-2-1.5-2-.6-4.2 2.7-3 3.7.3.9.2 3.7 2.9 8 6.1L37 36l1.5 1.2.6-.4.1-.3-.7-1.1L33 25l-6-10.4-2.7-4.3-.7-2.6c-.3-1-.4-2-.4-3l3-4.2L28 0l4.2.6L33.8 2l2.6 6 4.1 9.3L47 29.9l2 3.8 1 3.4.3 1h.7v-.5l.5-7.2 1-8.7 1-11.2.3-3.2 1.6-3.8 3-2L61 2.6l2 2.9-.3 1.8-1.1 7.7L59 27.1l-1.5 8.2h.9l1-1.1 4.1-5.4 6.9-8.6 3-3.5L77 13l2.3-1.8h4.3l3.1 4.7-1.4 4.9-4.4 5.6-3.7 4.7-5.3 7.1-3.2 5.7.3.4h.7l12-2.6 6.4-1.1 7.6-1.3 3.5 1.6.4 1.6-1.4 3.4-8.2 2-9.6 2-14.3 3.3-.2.1.2.3 6.4.6 2.8.2h6.8l12.6 1 3.3 2 1.9 2.7-.3 2-5.1 2.6-6.8-1.6-16-3.8-5.4-1.3h-.8v.4l4.6 4.5 8.3 7.5L89 80.1l.5 2.4-1.3 2-1.4-.2-9.2-7-3.6-3-8-6.8h-.5v.7l1.8 2.7 9.8 14.7.5 4.5-.7 1.4-2.6 1-2.7-.6-5.8-8-6-9-4.7-8.2-.5.4-2.9 30.2-1.3 1.5-3 1.2-2.5-2-1.4-3 1.4-6.2 1.6-8 1.3-6.4 1.2-7.9.7-2.6v-.2H49L43 72l-9 12.3-7.2 7.6-1.7.7-3-1.5.3-2.8L24 86l10-12.8 6-7.9 4-4.6-.1-.5h-.3L17.2 77.4l-4.7.6-2-2 .2-3 1-1 8-5.5Z"

extension NSBezierPath {
    /// The few path commands the mark uses: m l h v c z, large and small.
    convenience init(svg: String, box: CGFloat) {
        self.init()
        let pattern = try! NSRegularExpression(pattern: "[A-Za-z]|-?(?:\\d+\\.\\d+|\\.\\d+|\\d+)")
        var parts = pattern.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).map { String(svg[Range($0.range, in: svg)!]) }[...]
        var at = CGPoint.zero, start = CGPoint.zero, command: Character = "m"
        func number() -> CGFloat { CGFloat(Double(parts.removeFirst())!) }
        while let next = parts.first {
            if next.first!.isLetter { command = parts.removeFirst().first! }
            let isNear = command.isLowercase
            func point() -> CGPoint {
                let (x, y) = (number(), number())
                return isNear ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y)
            }
            switch command.lowercased() {
            case "m": at = point(); start = at; move(to: at); command = isNear ? "l" : "L"
            case "l": at = point(); line(to: at)
            case "h": let x = number(); at.x = isNear ? at.x + x : x; line(to: at)
            case "v": let y = number(); at.y = isNear ? at.y + y : y; line(to: at)
            case "c": let (a, b, c) = (point(), point(), point()); curve(to: c, controlPoint1: a, controlPoint2: b); at = c
            default: close(); at = start
            }
        }
    }
}
