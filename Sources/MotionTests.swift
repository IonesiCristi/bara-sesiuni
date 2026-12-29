import AppKit
import Metal
import QuartzCore

/// The bar of the tests, with a mouse of its own.
@MainActor final class MotionHand: BarDelegate {
    var did: [String] = [], act: (String, Int?) -> Void = { _, _ in }
    func open(_ id: String) { did.append("open \(id)") }
    func openNew() {}
    func close(_ id: String) {}
    func reorder(_ ids: [String]) { did.append("order " + ids.map { String($0.suffix(1)) }.joined()) }
    func toggleSplit() {}
    func moveHalf(_ side: Side) -> Bool { false }
    func dragging(_ tab: Tab?, over group: Int?) {}
    func drop(_ id: String, on group: Int?, order ids: [String]?) { did.append("drop \(id.suffix(1)) on \(group.map(String.init) ?? "window")"); act(id, group) }
    func openBeside(_ id: String) {}
    func menu(for id: String?) -> NSMenu { NSMenu() }
    func grab(_ pull: Pull, from: NSPoint) -> Bool { false }
    func pull() {}
    func letGoOfWindow() {}
    func fillScreen() {}
    func pick(_ group: Int?) {}
    func toggleExplorer() {}
    func pin(_ id: String) {}
    func openFiles(_ paths: [String], in group: Int) {}
}

@MainActor func motionTests(_ check: (String, Bool, Any) -> Void) async {
    let hand = MotionHand(), host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
    let bar = BarView(frame: NSRect(x: 0, y: 357, width: 1200, height: 43))
    host.contentView!.addSubview(bar)
    (bar.delegate, bar.slides, bar.isByHand) = (hand, true, true)
    func tab(_ id: String) -> Tab { Tab(id: "local_\(id)", title: "Sesiunea \(id)", state: .idle) }
    func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 400 - y), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func x(_ id: String) -> CGFloat { bar.drawn["local_\(id)"]?.x ?? bar.place.tabs.first { $0.tab.id == "local_\(id)" }!.frame.minX }
    func goal(_ id: String) -> CGFloat { bar.place.tabs.first { $0.tab.id == "local_\(id)" }!.frame.minX }
    let one = Strip(groups: [[tab("a"), tab("b"), tab("c")]], shown: ["local_a"], current: "local_a", active: 0)
    let two = Strip(groups: [[tab("a"), tab("b")], [tab("c")]], starts: [0, 600], shown: ["local_a", "local_c"], current: "local_c", isSplit: true, active: 1)
    bar.strip = one
    // The first strip comes up; then all is still.
    for _ in 0..<60 { bar.slide(1.0 / 60) }
    check("at rest every tab is drawn where a click finds it", bar.drawn.isEmpty, bar.drawn)
    let from = x("c")
    bar.strip = two
    check("a tab that goes to the other half starts from where it was", x("c") == from && goal("c") == 600, (x("c"), from, goal("c")))
    var way: [CGFloat] = [from], steps = 0
    while !bar.drawn.isEmpty, steps < 200 { bar.slide(1.0 / 60); way.append(x("c")); steps += 1 }
    check("it slides there without a jump or a step back, in under half a second", zip(way, way.dropFirst()).allSatisfy { $0 <= $1 && $1 - $0 < 140 } && steps < 30 && way.last == 600, (steps, way))
    check("a click in the middle of the way finds the tab where it goes", { bar.strip = one; bar.slide(0.016); let hit = bar.place.hit(CGPoint(x: goal("c") + 20, y: 20)); return hit == .tab("local_c") }(), x("c"))
    // Once more in the middle of a way: on from where it is drawn.
    bar.slide(0.03)
    let middle = x("c")
    bar.strip = two
    check("a change in the middle of the way goes on from there", x("c") == middle && middle > from, (x("c"), middle))
    for _ in 0..<60 { bar.slide(1.0 / 60) }
    // The divider, the size of the window and another title: at once.
    var other = two; other.starts = [0, 500]
    bar.strip = other
    check("a line that is pulled takes the tabs along at once", bar.drawn.isEmpty && x("c") == 500, x("c"))
    other.groups[1][0].title = "Alt nume"
    bar.strip = other
    check("so does another name", bar.drawn.isEmpty, bar.drawn)
    bar.strip = one
    bar.setFrameSize(NSSize(width: 1000, height: 43))
    check("another width of the window ends every way", bar.drawn.isEmpty, bar.drawn)
    bar.setFrameSize(NSSize(width: 1200, height: 43))

    // Off the screen, as when Claude starts again: at once, and with its buttons.
    func inks() -> CGFloat {
        let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
        bar.cacheDisplay(in: bar.bounds, to: rep)
        let new = bar.place.actions.first { $0.action == .new }!.frame, k = CGFloat(rep.pixelsWide) / bar.bounds.width
        return rep.colorAt(x: Int(new.midX * k), y: Int(new.midY * k))!.redComponent
    }
    let bright = inks()
    bar.strip = two; bar.slide(0.016)
    bar.isSeenByHand = false
    bar.strip = one
    bar.isSeenByHand = true
    check("what changes off the screen is in its place at once, with all buttons", bar.drawn.isEmpty && abs(inks() - bright) < 0.02 && x("c") == goal("c"), (bright, inks(), bar.drawn))
    // A new session gets its name: nothing blinks.
    var born = one; born.groups[0][1] = Tab(id: Pane.mainDraft, title: "Sesiunea b", state: .idle)
    bar.strip = born; for _ in 0..<60 { bar.slide(0.016) }
    bar.strip = one
    check("the same tab under another name does not blink", bar.drawn["local_b"]?.alpha ?? 1 == 1 && x("b") == goal("b"), bar.drawn)
    for _ in 0..<60 { bar.slide(0.016) }
    var more = one; more.groups[0].append(tab("d"))
    bar.strip = more
    var glow = [bar.drawn["local_d"]?.alpha ?? 1]
    for _ in 0..<20 { bar.slide(0.016); glow.append(bar.drawn["local_d"]?.alpha ?? 1) }
    check("a new tab comes up softly, never bright and then dark", glow[0] == 0 && zip(glow, glow.dropFirst()).allSatisfy { $0 <= $1 } && glow.last! > 0.95, glow)
    bar.strip = one; for _ in 0..<60 { bar.slide(0.016) }

    // By hand, inside the group: the others make room, step by step.
    let a = goal("a"), b = goal("b")
    bar.mouseDown(with: event(.leftMouseDown, a + 30, 20))
    bar.mouseDragged(with: event(.leftMouseDragged, a + 60, 20))
    bar.mouseDragged(with: event(.leftMouseDragged, b + 90, 20))
    bar.slide(0.016)
    let first = x("b")
    for _ in 0..<40 { bar.slide(0.016) }
    check("under a held tab the others slide away", first < b && first > a && abs(x("b") - a) < 0.5, (a, b, first, x("b")))
    let held = x("a")
    hand.act = { _, _ in }
    bar.mouseUp(with: event(.leftMouseUp, b + 90, 20))
    check("let go, it slides from the hand to its place", abs(x("a") - held) < 0.5 && hand.did.last == "order bac", (x("a"), held, hand.did))
    bar.strip = Strip(groups: [[tab("b"), tab("a"), tab("c")]], shown: ["local_a"], current: "local_a", active: 0)
    for _ in 0..<60 { bar.slide(0.016) }
    check("and all are at rest again", bar.drawn.isEmpty && goal("a") > goal("b"), bar.drawn)
    // Out of the bar.
    bar.strip = one; for _ in 0..<60 { bar.slide(0.016) }
    bar.mouseDown(with: event(.leftMouseDown, goal("b") + 30, 20))
    bar.mouseDragged(with: event(.leftMouseDragged, goal("b") + 60, 60))
    bar.mouseDragged(with: event(.leftMouseDragged, 900, 200))
    for _ in 0..<60 { bar.slide(0.016) }
    let picture = bar.heldPicture()
    check("out of the bar its place waits for it, and it is a picture under the mouse", abs(x("b") - goal("b")) < 0.5 && picture != nil && abs(picture!.grip.x - 30) < 1 && picture!.picture.size.height == 36, (x("b"), goal("b"), picture?.grip as Any))
    hand.act = { _, _ in bar.strip = Strip(groups: [[tab("a"), tab("c")], [tab("b")]], starts: [0, 600], shown: ["local_a", "local_b"], current: "local_b", isSplit: true, active: 1) }
    bar.mouseUp(with: event(.leftMouseUp, 900, 200))
    check("dropped, it flies from its place to the new half", hand.did.last == "drop b on window" && x("b") < 300 && goal("b") == 600, (hand.did, x("b"), goal("b")))
    for _ in 0..<60 { bar.slide(0.016) }
    check("nothing is left over", bar.drawn.isEmpty && !bar.isDragging, bar.drawn)
    // While the app builds the halves its own buttons are not there yet.
    var busy = bar.strip; busy.hasOwn = true; busy.isMoving = true
    func isClear() -> Bool {
        let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
        bar.cacheDisplay(in: bar.bounds, to: rep)
        let gap = bar.place.gap!, k = CGFloat(rep.pixelsWide) / bar.bounds.width
        return rep.colorAt(x: Int(gap.midX * k), y: Int(20 * k))!.alphaComponent == 0
    }
    bar.strip = busy
    let isShut = !isClear()
    busy.isMoving = false
    bar.strip = busy
    try? await Task.sleep(for: .milliseconds(Int(NSEvent.doubleClickInterval * 1000) + 80))
    check("the app's own buttons show when the halves are there", isShut && isClear(), isShut)

    // The light and the halves.
    let light = Curtain(), area = CGRect(x: 253, y: 78, width: 1474, height: 1038), left = CGRect(x: 253, y: 77, width: 738, height: 1040), right = CGRect(x: 991, y: 77, width: 737, height: 1040)
    var isGone = 0
    light.isStill = { false }
    light.gone = { isGone += 1 }
    light.stand(over: area, cocoa: NSRect(x: 253, y: 1, width: 1474, height: 1038))
    light.shine(left)
    light.shine(right)
    check("the light goes to where the tab would come", light.isUp && light.wished == nil && light.panel.ignoresMouseEvents, light.isUp)
    light.dim()
    light.cover([.init(key: "a", title: "A", frame: left, from: area), .init(key: "b", title: "B", frame: right, from: nil)], first: "b", wished: ["a", "b"])
    check("dropped, each new half has its card in its place", light.cards.count == 2 && light.cards["b"]!.frame == CGRect(x: 738, y: 0, width: 736, height: 1038) && light.cards["a"]!.frame == CGRect(x: 0, y: 0, width: 738, height: 1038), light.cards.mapValues(\.frame))
    check("the card hides what is under it", light.cards.values.allSatisfy { $0.box.opacity == 1 && $0.box.backgroundColor!.alpha == 1 }, 0)
    let fade = light.cards["a"]!.box.animation(forKey: "opacity") as? CABasicAnimation
    check("one that was not there comes softly", (fade?.fromValue as? NSNumber)?.doubleValue == 0 && fade?.duration == 0.12, fade as Any)
    try? await Task.sleep(for: .milliseconds(200))
    check("it stays until the app is there", light.cards.count == 2 && light.wished == ["a", "b"], light.cards.count)
    light.shine(left)
    check("another drag does not light up over it", light.cards["b"]!.box.opacity == 1 && light.wished != nil, 0)
    light.lift()
    check("then it is no longer waited for", light.wished == nil, 0)
    try? await Task.sleep(for: .milliseconds(900))
    check("and goes away by itself", light.cards.isEmpty && !light.isUp && !light.panel.isVisible && isGone == 0, light.cards.count)
    light.cover([.init(key: "a", title: "A", frame: left, from: nil)], first: nil, wished: ["a"])
    light.lift()
    light.cover([.init(key: "a", title: "A", frame: area, from: left)], first: "a", wished: ["a"])
    try? await Task.sleep(for: .milliseconds(900))
    check("a second drop before it is gone keeps it there", light.cards.count == 1 && light.wished == ["a"], light.cards.count)
    light.end()
    check("when the window moves it is gone at once", light.cards.isEmpty && !light.isUp, 0)
    light.cover([.init(key: "a", title: "A", frame: left, from: nil)], first: nil, wished: ["a"])
    try? await Task.sleep(for: .seconds(Curtain.most + 0.9))
    check("it never stays longer than six seconds", light.cards.isEmpty && isGone == 1 && light.wished == nil, isGone)
}

/// Draws the real layers with their real motion, at chosen moments, without a screen.
@MainActor final class Film {
    private let device = MTLCreateSystemDefaultDevice()!, queue: MTLCommandQueue, texture: MTLTexture, renderer: CARenderer, size: NSSize
    init(_ size: NSSize) {
        self.size = size
        queue = device.makeCommandQueue()!
        let how = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        how.usage = [.renderTarget, .shaderRead]
        how.storageMode = .shared
        texture = device.makeTexture(descriptor: how)!
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        renderer.bounds = CGRect(origin: .zero, size: size)
    }
    func frame(of layer: CALayer, at time: CFTimeInterval) -> CGImage {
        if renderer.layer !== layer { renderer.layer = layer }
        CATransaction.flush()
        renderer.beginFrame(atTime: time, timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let done = queue.makeCommandBuffer()!
        done.commit(); done.waitUntilCompleted()
        let row = Int(size.width) * 4
        var raw = [UInt8](repeating: 0, count: row * Int(size.height))
        texture.getBytes(&raw, bytesPerRow: row, from: MTLRegionMake2D(0, 0, Int(size.width), Int(size.height)), mipmapLevel: 0)
        // It counts from the bottom.
        let bytes = (0..<Int(size.height)).reversed().flatMap { raw[($0 * row)..<(($0 + 1) * row)] }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return CGImage(width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(size.width) * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

/// A split and a merge, as the person sees them, on a pretend window: one sheet of pictures for each.
@MainActor func filmMotion(to folder: String) async {
    let size = NSSize(width: 1200, height: 700), side: CGFloat = 200, film = Film(size)
    func tab(_ id: String, _ title: String) -> Tab { Tab(id: "local_\(id)", title: title, state: .idle) }
    let (a, b, c) = (tab("a", "Bara de sesiuni"), tab("b", "Magazin online"), tab("c", "Newsletter"))
    let one = Strip(groups: [[a, b, c]], shown: ["local_a"], current: "local_a", active: 0, hasOwn: true)
    let two = Strip(groups: [[a, c], [b]], starts: [0, 500], shown: ["local_a", "local_b"], current: "local_b", isSplit: true, active: 1, hasOwn: true)
    let area = CGRect(x: side, y: 45, width: 999, height: 654), full = CGRect(x: side, y: 44, width: 1000, height: 656)
    let left = CGRect(x: side, y: 44, width: 500, height: 656), right = CGRect(x: side + 500, y: 44, width: 500, height: 656)
    func chat(_ frame: CGRect, _ ink: NSColor) -> CALayer {
        let out = CALayer()
        out.frame = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
        out.backgroundColor = Look.dark.active.cgColor
        let wide = min(420, frame.width - 60)
        for i in 0..<20 {
            let line = CALayer()
            line.backgroundColor = ink.withAlphaComponent(0.35).cgColor
            line.frame = CGRect(x: (frame.width - wide) / 2, y: frame.height - 50 - CGFloat(i) * 28, width: wide * [0.9, 1, 0.7, 0.95, 0.4][i % 5], height: 9)
            out.addSublayer(line)
        }
        let edge = CALayer(); edge.backgroundColor = Look.dark.line.cgColor; edge.frame = CGRect(x: 0, y: 0, width: 1, height: frame.height); out.addSublayer(edge)
        return out
    }
    for (name, isSplit) in [("split", true), ("merge", false)] {
        let root = CALayer(), under = CALayer(), strip = CALayer(), curtain = Curtain()
        root.frame = CGRect(origin: .zero, size: size)
        root.backgroundColor = Look.dark.strip.cgColor
        root.addSublayer(under)
        curtain.isStill = { false }
        curtain.stand(over: area, cocoa: NSRect(x: area.minX, y: size.height - area.maxY, width: area.width, height: area.height))
        let cover = curtain.root
        cover.frame = CGRect(x: area.minX, y: size.height - area.maxY, width: area.width, height: area.height)
        root.addSublayer(cover)
        strip.frame = CGRect(x: side, y: size.height - 44, width: 988, height: 43)
        root.addSublayer(strip)
        let bar = BarView(frame: NSRect(x: 0, y: 0, width: 988, height: 43))
        (bar.slides, bar.isByHand) = (true, true)
        bar.strip = isSplit ? one : two
        for _ in 0..<60 { bar.slide(0.016) }
        let (green, blue) = (NSColor.systemGreen, NSColor.systemBlue)
        func window(_ halves: [CALayer]) { CATransaction.begin(); CATransaction.setDisableActions(true); under.sublayers?.forEach { $0.removeFromSuperlayer() }; halves.forEach(under.addSublayer); CATransaction.commit() }
        window(isSplit ? [chat(full, green)] : [chat(left, green), chat(right, blue)])
        // What happens when, in seconds.
        let deeds: [(Double, () -> Void)] = isSplit ? [
            (0.00, { curtain.shine(left) }), (0.25, { curtain.shine(right) }),
            (0.60, { curtain.dim(); bar.strip = two; bar.strip.isMoving = true; curtain.cover([.init(key: "b", title: "Magazin online", frame: right, from: nil)], first: "b", wished: ["a", "b"]) }),
            (0.80, { window([chat(left, green), chat(right, blue)]) }), (0.90, { bar.strip.isMoving = false; curtain.lift() }),
        ] : [
            (0.00, { curtain.shine(left) }),
            (0.60, { curtain.dim(); bar.strip = one; bar.strip.current = "local_b"; bar.strip.shown = ["local_b"]; bar.strip.isMoving = true; curtain.cover([.init(key: "b", title: "Magazin online", frame: full, from: right)], first: "b", wished: ["b"]) }),
            (0.75, { window([chat(full, green)]) }), (0.90, { window([chat(full, blue)]) }), (0.95, { bar.strip.isMoving = false; curtain.lift() }),
        ]
        // With FRAMES=1 each picture on its own, 25 in a second: for a small film.
        let isFilm = ProcessInfo.processInfo.environment["FRAMES"] != nil
        let times = isFilm ? Array(stride(from: 0.0, to: 1.8, by: 0.04)) : [0.05, 0.12, 0.2, 0.3, 0.4, 0.55, 0.63, 0.67, 0.72, 0.78, 0.86, 0.96, 1.05, 1.12, 1.2, 1.4]
        let begun = CACurrentMediaTime()
        var next = 0, shots: [CGImage] = [], last = begun
        for at in times {
            while next < deeds.count, deeds[next].0 <= at {
                let wait = begun + deeds[next].0 - CACurrentMediaTime()
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                deeds[next].1(); CATransaction.flush()
                last = CACurrentMediaTime()
                next += 1
            }
            let wait = begun + at - CACurrentMediaTime()
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            let now = CACurrentMediaTime()
            for _ in 0..<max(1, Int((now - last) / 0.008)) { bar.slide(0.008) }
            last = now
            let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
            bar.cacheDisplay(in: bar.bounds, to: rep)
            CATransaction.begin(); CATransaction.setDisableActions(true); strip.contents = rep.cgImage; CATransaction.commit()
            shots.append(film.frame(of: root, at: now))
        }
        if isFilm {
            for (i, shot) in shots.enumerated() {
                try! NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "%@/%@-%03d.png", folder, name, i)))
            }
            continue
        }
        let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4 * 610, pixelsHigh: 4 * 380, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        for (i, shot) in shots.enumerated() {
            let at = NSRect(x: CGFloat(i % 4) * 610 + 5, y: CGFloat(3 - i / 4) * 380 + 5, width: 600, height: 350)
            NSImage(cgImage: shot, size: size).draw(in: at)
            ("\(Int(times[i] * 1000)) ms" as NSString).draw(at: NSPoint(x: at.minX, y: at.maxY + 4), withAttributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.systemRed])
        }
        NSGraphicsContext.current?.flushGraphics()
        try! sheet.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
}

/// What a drag costs, in the real panels far outside every screen, and what they then show.
@MainActor func measureDrag(to folder: String) async {
    typealias Shoot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    let shoot = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Shoot.self) }
    func save(_ panel: NSPanel, _ name: String) {
        guard let image = shoot?(.null, 8, UInt32(panel.windowNumber), 1)?.takeRetainedValue() else { return print("  no picture of \(name)") }
        try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
    func say(_ name: String, _ times: [Double]) { let s = times.sorted(); print(String(format: "%@: middle %.2f ms, 95%% under %.2f ms, slowest %.1f ms", name, s[s.count / 2], s[s.count * 95 / 100], s.last!)) }
    func time(_ act: () -> Void) -> Double { let begun = CACurrentMediaTime(); act(); CATransaction.flush(); return (CACurrentMediaTime() - begun) * 1000 }
    let far = NSPoint(x: -9000, y: -9000), area = CGRect(x: 0, y: 0, width: 1474, height: 1038)
    let left = CGRect(x: 0, y: 0, width: 737, height: 1038), right = CGRect(x: 737, y: 0, width: 737, height: 1038)
    let curtain = Curtain(), ghost = Ghost(), bar = BarView(frame: NSRect(x: 0, y: 0, width: 1463, height: 43)), panel = Panel(view: bar, isTouchable: true)
    curtain.stand(over: area, cocoa: NSRect(origin: far, size: area.size))
    curtain.panel.orderBack(nil)
    var times: [Double] = []
    for i in 0..<120 { times.append(time { curtain.shine(i / 12 % 2 == 0 ? left : right) }); try? await Task.sleep(for: .milliseconds(8)) }
    say("the light, each step of the mouse", times)
    try? await Task.sleep(for: .milliseconds(250))
    save(curtain.panel, "panel-light")
    times = [time { curtain.dim(); curtain.cover([.init(key: "b", title: "Magazin online", frame: area, from: right)], first: "b", wished: ["b"]) }]
    say("the drop", times)
    try? await Task.sleep(for: .milliseconds(70))
    save(curtain.panel, "panel-way")
    try? await Task.sleep(for: .milliseconds(400))
    save(curtain.panel, "panel-card")
    curtain.end()
    let names = ["Bara de sesiuni", "Magazin online de flori", "Newsletter", "Un titlu ceva mai lung", "Plan de vacanță", "Rețete", "Test", "Buget familie", "Grădină", "Idei"]
    let list = names.enumerated().map { Tab(id: "local_\($0)", title: $1, state: $0 == 3 ? .working : .idle) }
    panel.setFrame(NSRect(origin: far, size: NSSize(width: 1463, height: 43)), display: true)
    panel.orderBack(nil)
    (bar.slides, bar.isByHand) = (true, true)
    bar.strip = Strip(groups: [Array(list[0..<6]), Array(list[6...])], starts: [0, 737], shown: ["local_0", "local_6"], current: "local_0", isSplit: true, active: 0, hasOwn: true)
    panel.displayIfNeeded()
    times = []
    for i in 0..<6 {
        let cut = i % 2 == 0 ? 4 : 7
        times.append(time { bar.strip = Strip(groups: [Array(list[0..<cut]), Array(list[cut...])], starts: [0, 737], shown: ["local_0", "local_7"], current: "local_7", isSplit: true, active: 1, hasOwn: true); panel.displayIfNeeded() })
        for _ in 0..<24 { times.append(time { bar.slide(0.008); panel.displayIfNeeded() }) }
    }
    say("the bar, each picture while ten tabs slide", times)
    func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 43 - y), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    bar.mouseDown(with: event(.leftMouseDown, 200, 20)); bar.mouseDragged(with: event(.leftMouseDragged, 260, 60)); bar.mouseDragged(with: event(.leftMouseDragged, 500, 300))
    for _ in 0..<60 { bar.slide(0.016) }
    panel.displayIfNeeded(); CATransaction.flush()
    save(panel, "panel-bar")
    times = []
    for i in 0..<100 { times.append(time { ghost.show(bar.heldPicture, look: .dark, at: NSPoint(x: -9000 + CGFloat(i), y: -9000)) }) }
    say("the tab under the mouse, each step", times)
    try? await Task.sleep(for: .milliseconds(200))
    save(ghost.panel, "panel-ghost")
    ghost.drop()
}
