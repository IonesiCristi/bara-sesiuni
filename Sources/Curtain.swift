import AppKit

/// The light under a dragged tab. After the drop it becomes the new half itself, in the window's own colour and with the
/// session's name, until the app has put the session there: the steps the app takes in between are not seen.
/// All of it moves in the window server, so nothing that the bar waits for can hold it up.
@MainActor final class Curtain {
    struct Half: Equatable { var key: String; var title: String; var frame: CGRect; var from: CGRect? }

    /// How long a card is at least there, so that its way is seen and does not flicker.
    static let least = 0.3
    /// The app has the half by then, and fills it.
    static let fill = 0.1
    /// Whatever hangs: what is under it is needed again.
    static let most = 6.0

    private let view = NSView()
    /// All that is drawn.
    let root = CALayer()
    private(set) lazy var panel = Panel(view: view, isTouchable: false)
    var look = Look.dark
    var isStill: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// It went away by itself.
    var gone: () -> Void = {}
    /// The halves as they will stand, while it hides the way there.
    private(set) var wished: [String]?
    private(set) var cards: [String: Card] = [:]
    private var light: Card?
    private var isDim = false
    /// The chat's part of the window, counted from the top of the main screen.
    private(set) var area = CGRect.zero
    private var begun = Date.distantPast
    private var turn = 0

    @MainActor final class Card {
        let box = CALayer(), edge = CALayer(), label = CALayer(), mark = CAShapeLayer(), name = CALayer()
        fileprivate(set) var frame = CGRect.zero
        init() {
            box.masksToBounds = true
            edge.anchorPoint = .zero
            for one in [edge, label] { one.opacity = 0; box.addSublayer(one) }
            label.addSublayer(mark); label.addSublayer(name)
        }
    }

    init() {
        // The window's round corner.
        (root.cornerRadius, root.maskedCorners, root.masksToBounds) = (16, .layerMaxXMinYCorner, true)
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer!.addSublayer(root)
    }

    var isUp: Bool { wished != nil || light != nil }

    /// Over which part of the window it can draw. `cocoa` is the same place in AppKit's own way of counting.
    func stand(over area: CGRect, cocoa: NSRect) {
        guard area != self.area || panel.frame != cocoa else { return }
        self.area = area
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: area.size)
        CATransaction.commit()
        panel.setFrame(cocoa, display: false)
    }

    // MARK: The light

    func shine(_ frame: CGRect) {
        guard wished == nil else { return }
        let to = place(frame).insetBy(dx: 6, dy: 6)
        turn += 1
        if let light {
            if isDim { isDim = false; Curtain.set(light.box, "opacity", 1, 0.1) }
            if light.frame != to { move(light, to, 10, 0.2) }
            return
        }
        clear()
        let one = Card()
        light = one
        paint(one.box, look.accent.withAlphaComponent(0.13), look.accent.withAlphaComponent(0.75), 1.5, 0)
        root.addSublayer(one.box)
        move(one, isStill() ? to : to.insetBy(dx: 14, dy: 14), 10, 0)
        fadeIn(one, 0.12)
        move(one, to, 10, 0.2)
    }

    /// The tab was let go, or is where it changes nothing.
    func dim() {
        guard let light, wished == nil, !isDim else { return }
        isDim = true
        Curtain.set(light.box, "opacity", 0, 0.14)
        leave(in: 0.15)
    }

    // MARK: The halves

    /// `first` is the half of the tab that was dropped: the light becomes that one.
    func cover(_ halves: [Half], first: String?, wished: [String]) {
        turn += 1
        begun = Date()
        isDim = false
        self.wished = wished
        let old = cards
        cards = [:]
        for half in halves.sorted(by: { a, _ in a.key != first }) {
            let to = place(half.frame), one: Card
            if let there = half.key == first ? light ?? old[half.key] : old[half.key] {
                if there === light { light = nil }
                one = there
                Curtain.set(one.box, "opacity", 1, 0.08)
            } else {
                one = Card()
                paint(one.box, look.active, .clear, 0, 0)
                move(one, half.from.map(place) ?? (isStill() ? to : to.insetBy(dx: 14, dy: 14)), half.from == nil ? 10 : 0, 0)
                root.addSublayer(one.box)
                fadeIn(one, 0.12)
            }
            cards[half.key] = one
            // The one that was dropped lies over the others.
            one.box.zPosition = half.key == first ? 1 : 0
            paint(one.box, look.active, look.accent.withAlphaComponent(0), 0, 0.14)
            one.edge.backgroundColor = look.line.cgColor
            Curtain.set(one.edge, "opacity", to.minX > 1 ? 1 : 0, 0.14)
            write(half.title, on: one)
            Curtain.set(one.label, "opacity", 1, 0.2)
            move(one, to, 0, 0.28)
        }
        for (key, one) in old where cards[key] == nil { Curtain.set(one.box, "opacity", 0, 0.12); drop(one, in: 0.14) }
        if let light { Curtain.set(light.box, "opacity", 0, 0.12); drop(light, in: 0.14); self.light = nil }
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + Curtain.most) { [weak self] in
            guard let self, mine == turn, self.wished != nil else { return }
            lift()
            gone()
        }
    }

    /// The app is there: what it shows comes through.
    func lift() {
        guard wished != nil else { return }
        wished = nil
        let wait = max(0, Curtain.least - Date().timeIntervalSince(begun)) + Curtain.fill
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, mine == turn else { return }
            for one in cards.values { Curtain.set(one.box, "opacity", 0, 0.24, .easeInEaseOut) }
            leave(in: 0.26)
        }
    }

    /// The window moved or went away: at once.
    func end() {
        guard isUp || !cards.isEmpty || panel.isVisible else { return }
        turn += 1
        wished = nil
        clear()
        panel.orderOut(nil)
    }

    private func leave(in seconds: Double) {
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, mine == turn else { return }
            clear()
            panel.orderOut(nil)
        }
    }

    private func drop(_ card: Card, in seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { card.box.removeFromSuperlayer() }
    }

    private func clear() {
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        cards = [:]
        light = nil
        isDim = false
    }

    // MARK: Layers

    private var fine: CGFloat { panel.backingScaleFactor }

    /// A layer counts from the bottom of the panel.
    private func place(_ frame: CGRect) -> CGRect {
        let one = frame.intersection(area)
        return one.isNull ? .zero : CGRect(x: one.minX - area.minX, y: area.maxY - one.maxY, width: one.width, height: one.height)
    }

    private func move(_ card: Card, _ to: CGRect, _ radius: CGFloat, _ seconds: Double) {
        let time = isStill() ? 0 : seconds
        card.frame = to
        Curtain.set(card.box, "position", NSValue(point: NSPoint(x: to.midX, y: to.midY)), time)
        Curtain.set(card.box, "bounds", NSValue(rect: NSRect(origin: .zero, size: to.size)), time)
        Curtain.set(card.box, "cornerRadius", radius, time)
        Curtain.set(card.edge, "bounds", NSValue(rect: NSRect(x: 0, y: 0, width: 1, height: to.height)), time)
        Curtain.set(card.label, "position", NSValue(point: NSPoint(x: to.width / 2, y: to.height / 2)), time)
    }

    private func fadeIn(_ card: Card, _ seconds: Double) {
        Curtain.set(card.box, "opacity", 0, 0)
        Curtain.set(card.box, "opacity", 1, seconds)
    }

    private func paint(_ box: CALayer, _ fill: NSColor, _ stroke: NSColor, _ width: CGFloat, _ seconds: Double) {
        Curtain.set(box, "backgroundColor", fill.cgColor, seconds)
        Curtain.set(box, "borderColor", stroke.cgColor, seconds)
        Curtain.set(box, "borderWidth", width, seconds)
    }

    private func write(_ title: String, on card: Card) {
        let short = title.count > 40 ? title.prefix(39) + "…" : title
        let text = NSAttributedString(string: short, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: look.off])
        let size = NSSize(width: ceil(text.size().width) + 2, height: ceil(text.size().height))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.name.contentsScale = fine
        card.name.contents = NSImage(size: size, flipped: false) { _ in text.draw(at: NSPoint(x: 1, y: 0)); return true }.layerContents(forContentsScale: fine)
        card.name.bounds = NSRect(origin: .zero, size: size)
        card.name.position = NSPoint(x: 0, y: -22)
        card.mark.path = Curtain.mark
        card.mark.fillColor = look.accent.cgColor
        card.mark.position = NSPoint(x: 0, y: 10)
        CATransaction.commit()
        guard card.mark.animation(forKey: "turn") == nil, !isStill() else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        (turn.fromValue, turn.toValue, turn.duration, turn.repeatCount) = (0, -2 * Double.pi, 4, .infinity)
        card.mark.add(turn, forKey: "turn")
    }

    /// Around its own middle, 26 points wide.
    private static let mark: CGPath = {
        let path = BarView.mark.copy() as! NSBezierPath
        var move = AffineTransform(scale: 0.26)
        move.translate(x: -50, y: -50)
        path.transform(using: move)
        return path.cgPath
    }()

    /// From where it is on the screen now, also in the middle of another way.
    private static func set(_ layer: CALayer, _ path: String, _ value: Any, _ seconds: Double, _ curve: CAMediaTimingFunction? = nil) {
        let from = layer.animation(forKey: path) != nil ? layer.presentation()?.value(forKeyPath: path) ?? layer.value(forKeyPath: path) : layer.value(forKeyPath: path)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: path)
        CATransaction.commit()
        guard seconds > 0 else { return layer.removeAnimation(forKey: path) }
        let way = CABasicAnimation(keyPath: path)
        (way.fromValue, way.toValue, way.duration) = (from, value, seconds)
        way.timingFunction = curve ?? CAMediaTimingFunction(controlPoints: 0.2, 0.85, 0.25, 1)
        layer.add(way, forKey: path)
    }
}

private extension CAMediaTimingFunction {
    static let easeInEaseOut = CAMediaTimingFunction(name: .easeInEaseOut)
}

/// The tab in the person's hand, once it has left the bar.
@MainActor final class Ghost {
    private static let margin: CGFloat = 14
    private let view = NSView()
    private(set) lazy var panel = Panel(view: view, isTouchable: false)
    private var card: CALayer?
    private var grip = NSPoint.zero
    private var turn = 0

    init() {
        view.layer = CALayer()
        view.wantsLayer = true
    }

    /// `grip` is where the mouse holds the picture, from its lower left corner.
    func show(_ make: () -> (picture: NSImage, grip: NSPoint)?, look: Look, at mouse: NSPoint) {
        if card == nil {
            guard let (picture, grip) = make() else { return }
            turn += 1
            let one = CALayer(), size = picture.size, m = Ghost.margin
            one.frame = NSRect(x: m, y: m, width: size.width, height: size.height)
            one.contentsScale = panel.backingScaleFactor
            one.contents = picture.layerContents(forContentsScale: panel.backingScaleFactor)
            (one.cornerRadius, one.borderWidth, one.borderColor) = (8, 1, look.line.cgColor)
            (one.shadowOpacity, one.shadowRadius, one.shadowOffset) = (0.45, 8, CGSize(width: 0, height: -3))
            one.shadowPath = CGPath(roundedRect: one.bounds, cornerWidth: 8, cornerHeight: 8, transform: nil)
            view.layer!.sublayers?.forEach { $0.removeFromSuperlayer() }
            view.layer!.addSublayer(one)
            panel.setContentSize(NSSize(width: size.width + 2 * m, height: size.height + 2 * m))
            (card, self.grip) = (one, grip)
            fade(one, from: 0, to: 0.94, scale: 0.94, 0.12)
        }
        panel.setFrameOrigin(NSPoint(x: mouse.x - grip.x - Ghost.margin, y: mouse.y - grip.y - Ghost.margin))
        if !panel.isVisible { panel.level = .popUpMenu; panel.orderFrontRegardless() }
    }

    func drop() {
        guard let one = card else { return }
        card = nil
        turn += 1
        let mine = turn
        fade(one, from: 0.94, to: 0, scale: 1, 0.14)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in if self?.turn == mine { self?.panel.orderOut(nil) } }
    }

    private func fade(_ one: CALayer, from: Float, to: Float, scale: CGFloat, _ seconds: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        one.opacity = to
        CATransaction.commit()
        let light = CABasicAnimation(keyPath: "opacity"), size = CABasicAnimation(keyPath: "transform.scale")
        (light.fromValue, light.toValue, size.fromValue, size.toValue) = (from, to, scale, 1)
        for way in [light, size] { way.duration = seconds; way.timingFunction = CAMediaTimingFunction(name: .easeOut); one.add(way, forKey: way.keyPath) }
    }
}
