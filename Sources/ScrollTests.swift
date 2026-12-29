import AppKit

/// A page in a real panel that nobody sees or can click: what scrolling costs, and whether the text stands still under the hand.
@MainActor final class PretendScreen {
    let panel = Cover(corners: [])
    init(_ view: NSView, _ size: NSSize) {
        panel.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: size), display: false)
        (panel.alphaValue, panel.ignoresMouseEvents) = (0, true)
        panel.page = view
        panel.orderBack(nil)
        draw()
    }
    func draw() { panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded(); CATransaction.flush() }
    func close() { panel.page = nil; panel.orderOut(nil) }

    struct Ride { var times: [Double] = [], jump: CGFloat = 0, tall: ClosedRange<CGFloat> = 0...0, end: CGFloat = 0
        var text: String {
            let s = times.sorted()
            return String(format: "middle %.1f ms, 95%% under %.1f ms, slowest %.1f ms; biggest jump %.0f pt; height %.0f…%.0f", s[s.count / 2], s[s.count * 95 / 100], s.last!, jump, tall.lowerBound, tall.upperBound)
        }
    }
    /// The same for a list.
    func ride(_ scroll: NSScrollView, _ step: CGFloat, _ count: Int, pause: UInt64 = 0) async -> Ride {
        var out = Ride()
        let clip = scroll.contentView
        for _ in 0..<count {
            let from = clip.bounds.minY, begun = Date()
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: 0, y: from + step), size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            draw()
            out.times.append(Date().timeIntervalSince(begun) * 1000)
            if pause > 0 { try? await Task.sleep(for: .milliseconds(pause)) }
        }
        out.end = clip.bounds.maxY
        return out
    }
    /// Scrolls down by `step` points, `count` times.
    func ride(_ text: NSTextView, _ step: CGFloat, _ count: Int, pause: UInt64 = 0) async -> Ride {
        var out = Ride(), low = CGFloat.infinity, high: CGFloat = 0
        let scroll = text.enclosingScrollView!, clip = scroll.contentView, manager = text.layoutManager!, box = text.textContainer!
        for _ in 0..<count {
            // A letter in the middle of the screen, and where it stands.
            let middle = NSPoint(x: 20, y: clip.bounds.midY)
            let at = manager.glyphIndex(for: middle, in: box)
            let was = manager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY - clip.bounds.minY
            let from = clip.bounds.minY
            let begun = Date()
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: 0, y: from + step), size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            draw()
            out.times.append(Date().timeIntervalSince(begun) * 1000)
            let went = clip.bounds.minY - from
            let now = manager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY - clip.bounds.minY
            out.jump = max(out.jump, abs(was - now - went))
            (low, high) = (min(low, text.frame.height), max(high, text.frame.height))
            if pause > 0 { try? await Task.sleep(for: .milliseconds(pause)) }
        }
        out.tall = low...high
        out.end = clip.bounds.maxY
        return out
    }
}

@MainActor func measureScroll() async {
    let home = NSTemporaryDirectory() + "bara-scroll-\(getpid())"
    try! FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    var files: [(String, String)] = []
    for path in CommandLine.arguments.dropFirst(2) { files.append(((path as NSString).lastPathComponent, path)) }
    let big = home + "/mare.swift"
    try! (0..<26_000).map { "    let value\($0) = compute(\"text \($0)\", \($0 % 97)) // a note" }.joined(separator: "\n").write(toFile: big, atomically: true, encoding: .utf8)
    files.append(("26,000 lines of code", big))
    let log = home + "/jurnal.log"
    try! (0..<26_000).map { "2026-12-29 10:\($0 % 60) linia \($0) " + String(repeating: "cuvinte ", count: $0 % 9) }.joined(separator: "\n").write(toFile: log, atomically: true, encoding: .utf8)
    files.append(("26,000 lines of a log", log))
    let huge = home + "/uriaș.swift"
    try! String(repeating: try! String(contentsOfFile: big, encoding: .utf8) + "\n", count: 7).write(toFile: huge, atomically: true, encoding: .utf8)
    files.append(("10 MB of code", huge))
    for (name, path) in files {
        let begun = Date()
        let page = FilePage(path: path, look: .dark), screen = PretendScreen(page, NSSize(width: 620, height: 900))
        for _ in 0..<300 where page.text == nil { try? await Task.sleep(for: .milliseconds(5)) }
        screen.draw()
        let opened = Date().timeIntervalSince(begun) * 1000
        guard let text = page.text else { print("\(name): no text"); continue }
        let since = Date()
        while !page.isMeasured, Date().timeIntervalSince(since) < 20 { try? await Task.sleep(for: .milliseconds(2)) }
        let measured = Date().timeIntervalSince(since) * 1000
        try? await Task.sleep(for: .milliseconds(250))
        print(name, String(format: "(on screen in %.0f ms, all lines %.0f ms later)", opened, measured))
        print("  slowly:", await screen.ride(text, 36, 160, pause: 4).text)
        print("  fast:  ", await screen.ride(text, 420, 60, pause: 4).text)
        // At the end of it: another width, step by step, and a line more on top, as when Claude writes there.
        let clip = text.enclosingScrollView!.contentView
        clip.scroll(to: NSPoint(x: 0, y: max(0, text.frame.height - clip.bounds.height))); screen.draw()
        var steps: [Double] = []
        for i in 1...12 {
            let begun = Date()
            screen.panel.setFrame(NSRect(x: 60, y: 60, width: 620 - CGFloat(i) * 5, height: 900), display: false); screen.draw()
            steps.append(Date().timeIntervalSince(begun) * 1000)
            try? await Task.sleep(for: .milliseconds(8))
        }
        while !page.isMeasured { try? await Task.sleep(for: .milliseconds(5)) }
        print(String(format: "  at the end, a width step: middle %.0f ms, slowest %.0f ms", steps.sorted()[6], steps.max()!))
        if path.hasPrefix(home) {
            let old = try! String(contentsOfFile: path, encoding: .utf8)
            try! ("// nou\n" + old).write(toFile: path, atomically: true, encoding: .utf8)
            page.checkDisk()
            var longest = 0.0, last = Date()
            let end = Date().addingTimeInterval(8)
            while Date() < end, !text.string.hasPrefix("// nou") || !page.isMeasured { try? await Task.sleep(for: .milliseconds(1)); screen.draw(); longest = max(longest, Date().timeIntervalSince(last) * 1000); last = Date() }
            print(String(format: "  at the end, a line more on top: the longest stop %.0f ms", longest))
        }
        screen.close()
    }
    try! FileManager.default.createDirectory(atPath: home + "/many", withIntermediateDirectories: true)
    for i in 0..<3000 { FileManager.default.createFile(atPath: home + "/many/file \(i).ts", contents: nil) }
    let list = ExplorerView(frame: .zero), screen = PretendScreen(list, NSSize(width: 244, height: 900))
    list.show(home + "/many")
    try? await Task.sleep(for: .milliseconds(500))
    screen.draw()
    print("the list of 3000 files\n  slowly:", await screen.ride(list.scroll, 36, 160, pause: 4).text)
    print("  fast:  ", await screen.ride(list.scroll, 420, 60, pause: 4).text)
    screen.close()
    try? FileManager.default.removeItem(atPath: home)
}
