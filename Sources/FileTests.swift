import AppKit

/// The explorer and the open files, in a folder made for the test.
/// Counts how often it is put somewhere.
final class CountedCover: Cover {
    static var sets = 0
    override func setFrame(_ frame: NSRect, display: Bool) { CountedCover.sets += 1; super.setFrame(frame, display: display) }
}

@_optimize(none) @MainActor func fileTests(_ check: (String, Bool, Any) -> Void) async {
    func ok(_ name: String, _ isTrue: Bool, _ got: @autoclosure () -> Any = "") { check(name, isTrue, isTrue ? "" : got()) }
    func wait(_ test: () -> Bool) async -> Bool {
        for _ in 0..<150 { if test() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return test()
    }
    let A = "local_a", B = "local_b", C = "local_c", D = "local_d", x = FileID.of("/p/x.md"), y = FileID.of("/p/y.md"), z = FileID.of("/p/z.md")

    // MARK: which file lies over which half
    var desk = Desk()
    desk.follow([[A, B, C]], shown: [[B]])
    desk.open(x, in: 0, isLook: true)
    ok("a file opens right after the tab the person is in", desk.slots[0].order == [A, B, x, C] && desk.slots[0].top == x, desk)
    desk.open(y, in: 0, isLook: true)
    ok("a look at the next file takes the place of the last look", desk.files == [y], desk)
    desk.pin(y); desk.open(z, in: 0, isLook: true)
    ok("a file that was pinned stays", desk.slots[0].order == [A, B, y, z, C] && desk.slots[0].preview == z, desk)
    desk.take(z)
    ok("a closed file gives way to what the person saw before", desk.slots[0].top == y, desk)
    desk.take(y)
    ok("and with no file left the session is there", desk.slots[0].top == nil && desk.files.isEmpty, desk)
    desk.open(x, in: 0, isLook: false); desk.uncover(0); desk.open(y, in: 0, isLook: false); desk.take(y)
    ok("closing goes back to the session when that was seen last", desk.slots[0].top == nil && desk.files == [x], desk)
    desk.open(x, in: 0, isLook: false)
    desk.follow([[A, B, C]], shown: [[C]])
    ok("another session on screen comes to light", desk.slots[0].top == nil && desk.files == [x])
    desk.open(x, in: 0, isLook: false)
    desk.follow([[A, C], [B]], shown: [[C], [B]])
    ok("after a split the file stays with its half", desk.slots[0].top == x && desk.slots[1].files.isEmpty, desk)
    desk.follow([[B], [A, C]], shown: [[B], [C]])
    ok("and goes along when the halves change places", desk.slots[1].top == x && desk.slots[0].files.isEmpty, desk)
    desk.follow([[B, A, C]], shown: [[B]])
    ok("a half that goes leaves its file to the other", desk.files == [x] && desk.slots.count == 1, desk)
    desk.open(x, in: 0, isLook: false)
    desk.follow([[Pane.mainDraft, B, A, C]], shown: [[Pane.mainDraft]])
    desk.open(x, in: 0, isLook: false)
    desk.rename(session: Pane.mainDraft, to: D)
    desk.follow([[D, B, A, C]], shown: [[D]])
    ok("a new session that gets its name does not take the file away", desk.slots[0].top == x, desk)
    desk.follow([[B, A, C]], shown: [[B]])
    desk.follow([[A], [B, C]], shown: [[A], [B]])
    desk.open(x, in: 0, isLook: false); desk.open(x, in: 1, isLook: false)
    ok("a file is open once: opened in the other half, it moves there", desk.slot(of: x) == 1 && desk.files == [x], desk)
    desk.rename { $0 == "/p/x.md" ? "/q/n.md" : nil }
    ok("a file with a new name keeps its tab", desk.files == [FileID.of("/q/n.md")] && desk.slots[1].top == FileID.of("/q/n.md"))
    desk = Desk(); desk.follow([[A, B]], shown: [[A]]); desk.open(x, in: 0, isLook: false)
    desk.follow([[B], [A]], shown: [[B], [A]], moved: A)
    ok("a session taken out from under a file leaves the file where it was", desk.slots[0].top == x && desk.slots[1].files.isEmpty && desk.slots[1].top == nil, desk)
    desk = Desk(); desk.follow([[A, B, C]], shown: [[A]]); desk.open(x, in: 0, isLook: false)
    desk.follow([[B, C]], shown: [[B]])
    ok("the session under a file is closed: the file stays on screen", desk.slots[0].top == x, desk)
    desk = Desk(); desk.follow([[A, B, D], [C]], shown: [[A], [C]]); desk.open(z, in: 1, isLook: false)
    desk.follow([[A, B, D, C]], shown: [[C]])
    ok("one view of the half with the file keeps the file on screen", desk.slots[0].top == z, desk)
    desk = Desk(); desk.follow([[Pane.mainDraft, A]], shown: [[Pane.mainDraft]]); desk.open(x, in: 0, isLook: false)
    desk.follow([[B, A]], shown: [[B]])
    ok("an older session that comes over an empty new one is seen", desk.slots[0].top == nil, desk)
    desk = Desk(); desk.follow([[A], [C]], shown: [[A], [C]]); desk.open(y, in: 0, isLook: false); desk.open(z, in: 1, isLook: false)
    let parted = desk
    desk.follow([[A, C]], shown: [[A]]); desk.follow([[A], [C]], shown: [[A], [C]]); desk.returned(to: parted)
    ok("the halves of before come back with their files", desk.slots[0].top == y && desk.slots[1].top == z && desk.files.count == 2, desk)
    ok("the open files outlive the bar", (try? JSONDecoder().decode(Desk.self, from: JSONEncoder().encode(desk))) == desk)

    var random = Random(seed: UInt64(ProcessInfo.processInfo.environment["SEED"] ?? "1")! &+ 77), bad: [String] = []
    for day in 0..<3000 where bad.count < 3 {
        var desk = Desk(), sessions = [A, B, C, D], groups = [[A, B, C, D]], shown = [[A]], trail = "", open = Set<String>(), parted: Desk?
        desk.follow(groups, shown: shown)
        for _ in 0..<14 {
            let id = FileID.of("/p/\(Int.random(in: 0..<6, using: &random))"), was = desk
            switch Int.random(in: 0..<9, using: &random) {
            case 0...2:
                let g = Int.random(in: 0..<groups.count, using: &random), isLook = Bool.random(using: &random)
                trail += " open \(id.suffix(1)) in \(g) \(isLook)"
                if let gone = desk.open(id, in: g, isLook: isLook) { open.remove(gone) }
                open.insert(id)
                if desk.slots[g].top != id { bad.append("day \(day): opened, not shown\(trail)") }
            case 3: trail += " close \(id.suffix(1))"; desk.take(id); open.remove(id)
            case 4: let g = Int.random(in: 0..<groups.count, using: &random); trail += " uncover \(g)"; desk.uncover(g)
            case 5: let g = Int.random(in: 0..<groups.count, using: &random); trail += " order \(g)"; desk.reorder(desk.slots[g].order.shuffled(using: &random), in: g)
                // The bar keeps the order of the sessions too.
                groups[g] = desk.slots[g].order.filter { !FileID.isFile($0) }
            case 6: trail += " pin"; desk.pin(id)
            default:
                // The window changes: other halves, other sessions in them.
                let count = Int.random(in: 1...3, using: &random)
                sessions.shuffle(using: &random)
                shown = (0..<count).map { [sessions[$0]] }
                groups = shown
                for one in sessions[count...] { groups[Int.random(in: 0..<count, using: &random)].append(one) }
                if Bool.random(using: &random) { parted = desk }
                trail += " window \(groups.map { $0.map { String($0.suffix(1)) }.joined() })"
                desk.follow(groups, shown: shown, moved: Bool.random(using: &random) ? sessions[0] : nil)
                if let old = parted, old.slots.count == count, Bool.random(using: &random) { desk.returned(to: old); trail += " returned"; parted = nil }
            }
            if Set(desk.files) != open || desk.files.count != open.count { bad.append("day \(day): files \(desk.files), wanted \(open)\(trail)"); break }
            if desk.slots.count != groups.count || zip(desk.slots, groups).contains(where: { Set($0.order.filter { !FileID.isFile($0) }) != Set($1) }) { bad.append("day \(day): \(desk.slots.map(\.order)) over \(groups)\(trail)"); break }
            if desk.slots.contains(where: { slot in slot.top.map { !slot.order.contains($0) } ?? false || slot.preview.map { !slot.order.contains($0) } ?? false || Set(slot.order).count != slot.order.count }) { bad.append("day \(day): \(desk.slots) after \(was)\(trail)"); break }
            var same = desk
            same.follow(groups, shown: shown)
            if same != desk { bad.append("day \(day): not at rest \(desk) → \(same)\(trail)"); break }
        }
    }
    ok("3000 random days of files: none is lost, none twice, each half has its own", bad.isEmpty, "\n     " + bad.joined(separator: "\n     "))

    // MARK: colours
    func paint(_ text: String, _ kind: String) -> [String] {
        let units = Array(text.utf16)
        return Paint.strokes(units, kind: kind).map { "\($0.ink):" + String(decoding: units[$0.at..<$0.end], as: UTF16.self) }
    }
    ok("colours of code", paint("const a = \"b\\\"c\" // d\nlet n = 12.5", "ts") == ["keyword:const", "string:\"b\\\"c\"", "comment:// d", "keyword:let", "number:12.5"], paint("const a = \"b\\\"c\" // d\nlet n = 12.5", "ts"))
    ok("colours of JSON", paint("{\"a\": \"b\", \"c\": true}", "json") == ["key:\"a\"", "string:\"b\"", "key:\"c\"", "keyword:true"], paint("{\"a\": \"b\", \"c\": true}", "json"))
    ok("colours of Markdown", paint("# Titlu\nun **bold** și `cod` [x](y)\n#fără\n```\na\n```", "md") == ["heading:# Titlu", "strong:**bold**", "string:`cod`", "string:[x]", "link:(y)", "string:```", "string:a", "string:```"], paint("# Titlu\nun **bold** și `cod` [x](y)\n#fără\n```\na\n```", "md"))
    ok("colours of HTML", paint("<a href=\"b\">c</a><!-- d -->", "html") == ["tag:<a", "key:href", "string:\"b\"", "tag:>", "tag:</a", "tag:>", "comment:<!-- d -->"], paint("<a href=\"b\">c</a><!-- d -->", "html"))
    ok("a «#» in the middle of a word begins no comment", paint("echo $# a#b # c", "sh") == ["keyword:echo", "comment:# c"], paint("echo $# a#b # c", "sh"))
    let bits = ["\"", "'", "`", "/*", "*/", "//", "#", "\n", "<", ">", "<!--", "-->", "**", "[", "](", ")", "a", "ă", "🙂", "\\", "```", "1.", ":", " ", "\"\"\"", "--", "if", "]"]
    var isGood = true
    for i in 0..<4000 {
        let text = Array((0..<Int.random(in: 0..<25, using: &random)).map { _ in bits.randomElement(using: &random)! }.joined().utf16)
        let kind = ["ts", "json", "css", "py", "swift", "go", "sh", "yml", "sql", "lua", "md", "html", "xyz"][i % 13]
        var at = 0
        for one in Paint.strokes(text, kind: kind) { if one.at < at || one.end <= one.at || one.end > text.count { isGood = false; print("     \(kind) \(String(decoding: text, as: UTF16.self)) \(one)") }; at = one.end }
        if !isGood { break }
    }
    ok("4000 random texts: colours never overlap or run over the end", isGood)
    let big = Array(String(repeating: "const value = { name: \"text\", count: 12 } // note\n", count: 40_000).utf16), t0 = Date()
    _ = Paint.strokes(big, kind: "ts")
    ok("two million letters are read fast", Date().timeIntervalSince(t0) < 1.5, Date().timeIntervalSince(t0))

    // MARK: reading and writing
    let files = FileManager.default, home = files.temporaryDirectory.appendingPathComponent("bara-\(UUID().uuidString)").resolvingSymlinksInPath().path
    try! files.createDirectory(atPath: home + "/src/deep", withIntermediateDirectories: true)
    Unsaved.folder = URL(fileURLWithPath: home + "-unsaved")
    defer { try? files.removeItem(atPath: home); try? files.removeItem(at: Unsaved.folder) }
    func put(_ path: String, _ text: String) { try! Data(text.utf8).write(to: URL(fileURLWithPath: home + "/" + path)) }
    func read(_ path: String) -> String { (try? String(contentsOfFile: home + "/" + path, encoding: .utf8)) ?? "-" }
    for data in [Data("a\nă\n".utf8), Data([0xEF, 0xBB, 0xBF]) + Data("a\r\nb\r\n".utf8), Data("a\r\nb\r\n".utf8), Data(), "ăîșț\n".data(using: .windowsCP1250) ?? Data([0xE3, 0x0A]), Data([0xFF, 0xFE]) + "aă\n".data(using: .utf16LittleEndian)!] {
        ok("a text that is read and written is the same to the last bit", TextFile(data)?.data == data, [TextFile(data)?.data as Any, data])
    }
    ok("UTF-8 with a broken letter is not read as an old writing", TextFile(Data("Știri și știință".utf8.dropLast())) == nil || TextFile(Data("Știri și știință".utf8) + Data([0xC4])) == nil)
    var bytes = Data("Știri și ".utf8); bytes.append(0xC4); bytes.append(Data(" altele".utf8))
    ok("nor with one in the middle", TextFile(bytes) == nil)
    ok("what is no text is not taken for one", TextFile(Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 1])) == nil && TextFile(Data((0..<600).map { UInt8($0 % 9) })) == nil)
    put("run.sh", "echo a\n"); chmod(home + "/run.sh", 0o755)
    try! files.createSymbolicLink(atPath: home + "/link.sh", withDestinationPath: home + "/run.sh")
    var sh = TextFile(try! Data(contentsOf: URL(fileURLWithPath: home + "/link.sh")))!; sh.text = "echo b\n"
    try! sh.write(to: home + "/link.sh")
    ok("a save keeps the rights of the file, and the link to it", read("run.sh") == "echo b\n" && (try! files.attributesOfItem(atPath: home + "/run.sh"))[.posixPermissions] as? Int == 0o755 && (try? files.destinationOfSymbolicLink(atPath: home + "/link.sh")) != nil)

    // MARK: a page
    put("a.md", "unu\ndoi\ntrei\n")
    let page = FilePage(path: home + "/a.md", look: .dark)
    let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: .borderless, backing: .buffered, defer: true)
    page.frame = host.contentView!.bounds; host.contentView!.addSubview(page)
    let isRead = await wait { page.text != nil }
    ok("a page shows its text", isRead && page.text?.string == "unu\ndoi\ntrei\n")
    func type(_ words: String, at: Int) { page.text!.setSelectedRange(NSRange(location: at, length: 0)); page.text!.insertText(words, replacementRange: NSRange(location: at, length: 0)) }
    type("zero\n", at: 0)
    page.keep()
    ok("what is typed is not saved yet, but safe", page.isDirty && read("a.md") == "unu\ndoi\ntrei\n" && Unsaved.of(page.path)?.text == "zero\nunu\ndoi\ntrei\n")
    let again = FilePage(path: home + "/a.md", look: .dark)
    _ = await wait { again.text != nil }
    ok("the bar started anew has it still", again.isDirty && again.text?.string == "zero\nunu\ndoi\ntrei\n")
    ok("saved, it is on the disk and nothing waits", page.save() && read("a.md") == "zero\nunu\ndoi\ntrei\n" && !page.isDirty && Unsaved.of(page.path) == nil)
    page.text!.setSelectedRange(NSRange(location: 12, length: 0))
    put("a.md", "zero\nunu\ndoi\nnou\ntrei\n"); page.checkDisk()
    let isFollowed = await wait { page.text?.string == "zero\nunu\ndoi\nnou\ntrei\n" }
    ok("what Claude writes shows at once, and the cursor stays", isFollowed && !page.isDirty && page.text!.selectedRange().location == 12, page.text!.selectedRange())
    type("X", at: 0); put("a.md", "altceva\n"); page.checkDisk()
    try? await Task.sleep(for: .milliseconds(120))
    ok("but never over what the person typed", page.text!.string.hasPrefix("Xzero") && !page.save() && page.banner?.titles.count == 3 && read("a.md") == "altceva\n")
    page.banner?.choose(1)
    ok("the person takes what is on the disk", page.text?.string == "altceva\n" && !page.isDirty && page.banner == nil)
    type("Y", at: 0); put("a.md", "iar\n"); page.checkDisk(); _ = page.save(); page.banner?.choose(0)
    ok("or their own", read("a.md") == "Yaltceva\n" && !page.isDirty)
    try! files.removeItem(atPath: home + "/a.md"); page.checkDisk()
    ok("a file that is gone from the disk says so, and a save brings it back", page.isGone && page.save() && read("a.md") == "Yaltceva\n" && !page.isGone)
    page.text!.selectAll(nil); page.text!.insertText("a\n\tb", replacementRange: page.text!.selectedRange()); page.text!.insertNewline(nil)
    ok("a new line begins where the last one did", page.text!.string == "a\n\tb\n\t", page.text!.string)
    page.text!.selectAll(nil); page.text!.insertText("a\nb\n", replacementRange: page.text!.selectedRange()); page.text!.selectAll(nil); page.text!.insertTab(nil)
    let isIn = page.text!.string; page.text!.insertBacktab(nil)
    ok("Tab moves the chosen lines in, ⇧Tab out", isIn == "    a\n    b\n" && page.text!.string == "a\nb\n", isIn)
    page.text!.selectAll(nil); page.text!.insertText("x\n    unu", replacementRange: page.text!.selectedRange()); page.text!.setSelectedRange(NSRange(location: 9, length: 0)); page.text!.insertBacktab(nil)
    ok("⇧Tab with only a cursor chooses nothing", page.text!.string == "x\nunu" && page.text!.selectedRange() == NSRange(location: 5, length: 0), page.text!.selectedRange())
    page.text!.selectAll(nil); page.text!.insertText("    unu doi", replacementRange: page.text!.selectedRange()); page.text!.setSelectedRange(NSRange(location: 8, length: 3)); page.text!.insertBacktab(nil)
    ok("and a chosen word stays the chosen one", page.text!.selectedRange() == NSRange(location: 4, length: 3), page.text!.selectedRange())
    ok("one kind of line end", CodeView.plain("a\r\nb\rc\n") == "a\nb\nc\n")
    func press(_ letter: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
    }
    var answers: [String] = []
    page.ask("?", [("da", { answers.append("da"); page.dismiss() }), ("nu", { answers.append("nu"); page.dismiss() })], takesReturn: true)
    ok("Return is the first answer", page.key(press("\r", 36, [])) && answers == ["da"])
    page.ask("?", [("da", { answers.append("da"); page.dismiss() }), ("nu", { answers.append("nu"); page.dismiss() })], takesReturn: true)
    page.text!.insertText("mai", replacementRange: page.text!.selectedRange())
    ok("but not once the person writes on", !page.key(press("\r", 36, [])) && answers == ["da"] && page.key(press("\u{1b}", 53, [])) && answers == ["da", "nu"], answers)
    ok("the step of a file is its own", FilePage.step(Array("a\n  b\n    c\n".utf16)) == "  " && FilePage.step(Array("a\n\tb\n".utf16)) == "\t" && FilePage.step(Array("a\n    b\n".utf16)) == "    ")
    page.revert()

    put("dus.md", "aici\n")
    let away = FilePage(path: home + "/dus.md", look: .dark); _ = await wait { away.text != nil }
    try! files.moveItem(atPath: home + "/dus.md", toPath: home + "/dus2.md"); away.checkDisk()
    let wasGone = away.isGone
    try! files.moveItem(atPath: home + "/dus2.md", toPath: home + "/dus.md"); away.checkDisk()
    ok("a file that is away and back is there again", wasGone && !away.isGone)
    try! files.removeItem(atPath: home + "/dus.md"); away.checkDisk()
    away.text!.insertText("q", replacementRange: NSRange(location: 0, length: 0)); away.text!.insertText("", replacementRange: NSRange(location: 0, length: 1))
    put("dus.md", "aici\n"); away.checkDisk()
    put("dus.md", "acolo\n"); away.checkDisk()
    let isNow = await wait { away.text!.string == "acolo\n" }
    ok("away and back with nothing changed: it follows again", isNow && !away.isDirty, away.text!.string)
    put("dus.md", "a\u{306}\n"); away.checkDisk(); _ = await wait { away.text!.string.utf16.count == 3 }
    put("dus.md", "\u{103}\n"); away.checkDisk()
    let isOne = await wait { away.text!.string.utf16.count == 2 }
    ok("«ă» written in another way is a change too", isOne, Array(away.text!.string.utf16))
    away.text!.insertText("Q", replacementRange: NSRange(location: 0, length: 0)); away.keep()
    chmod(home + "/dus.md", 0)
    let locked = FilePage(path: home + "/dus.md", look: .dark); _ = await wait { locked.text != nil }
    ok("a file that cannot be read now keeps what was typed", locked.isDirty && locked.text?.string == "Q\u{103}\n")
    let early = FilePage(path: home + "/dus.md", look: .dark); early.forget()
    ok("a page closed before it was read throws nothing away", Unsaved.of(home + "/dus.md") != nil)
    chmod(home + "/dus.md", 0o644); try! files.removeItem(atPath: home + "/dus.md"); Unsaved.drop(home + "/dus.md")

    // Its own line ends, though it was away when the page came.
    let ends = home + "/win.txt", windows = Data([0xEF, 0xBB, 0xBF]) + Data("unu\r\ndoi\r\n".utf8)
    try! windows.write(to: URL(fileURLWithPath: ends))
    let win = FilePage(path: ends, look: .dark); _ = await wait { win.text != nil }
    win.text!.insertText("X", replacementRange: NSRange(location: 0, length: 0)); win.keep()
    try! files.moveItem(atPath: ends, toPath: ends + "2")
    let lone = FilePage(path: ends, look: .dark); _ = await wait { lone.text != nil }
    try! files.moveItem(atPath: ends + "2", toPath: ends); lone.checkDisk()
    ok("a save keeps the line ends and the mark of the file that is there", lone.save() && files.contents(atPath: ends) == Data([0xEF, 0xBB, 0xBF]) + Data("Xunu\r\ndoi\r\n".utf8), files.contents(atPath: ends) as Any)
    try! files.removeItem(atPath: ends)

    func opened(_ name: String) async -> FilePage { let one = FilePage(path: home + "/" + name, look: .dark); _ = await wait { if case .loading = one.body { return false }; return true }; return one }
    put("k.md", "unu\n")
    var kept = await opened("k.md"); kept.text!.insertText("X", replacementRange: NSRange(location: 0, length: 0)); kept.keep()
    put("k.md", "Claude a scris\n")
    kept = await opened("k.md")
    ok("kept text, and Claude wrote meanwhile: a save asks", kept.isDirty && kept.text!.string == "Xunu\n" && !kept.save() && kept.banner != nil && read("k.md") == "Claude a scris\n")
    kept.banner?.choose(1)
    ok("and the person can take Claude's", kept.text!.string == "Claude a scris\n" && Unsaved.of(kept.path) == nil)
    kept.text!.insertText("Y", replacementRange: NSRange(location: 0, length: 0)); kept.keep()
    kept = await opened("k.md")
    ok("nobody wrote meanwhile: a save asks nothing", kept.save() && read("k.md") == "YClaude a scris\n" && kept.banner == nil)
    put("k.md", "iar Claude\n"); try! files.moveItem(atPath: home + "/k.md", toPath: home + "/l.md"); kept.moved(to: home + "/l.md"); kept.checkDisk()
    let isFresh = await wait { kept.text!.string == "iar Claude\n" }
    ok("a new name does not hide what Claude wrote", isFresh, kept.text!.string)
    kept.text!.insertText("Z", replacementRange: NSRange(location: 0, length: 0)); kept.keep()
    try! Data([0, 1, 2, 0]).write(to: URL(fileURLWithPath: home + "/l.md"))
    let broken = await opened("l.md")
    ok("a file that is no text any more does not take the kept text along", broken.isDirty && broken.text?.string == "Ziar Claude\n" && Unsaved.of(broken.path) != nil)
    broken.revert(); _ = await wait { broken.text == nil }
    try! Data([0x6C, 0xE3, 0x0A]).write(to: URL(fileURLWithPath: home + "/vechi.txt"))
    let ancient = await opened("vechi.txt")
    ancient.text!.insertText("è", replacementRange: NSRange(location: 0, length: 0))
    ok("an old writing is not changed without a question", !ancient.save() && ancient.banner?.titles.first == "Fă-l UTF-8" && files.contents(atPath: home + "/vechi.txt") == Data([0x6C, 0xE3, 0x0A]), ancient.text!.string)
    ancient.banner?.choose(0)
    ok("and then as a whole", read("vechi.txt") == "èlă\n")

    // MARK: scrolling
    do {
        put("lung.swift", (0..<4000).map { "    let v\($0) = \"\($0)\" // " + String(repeating: "x", count: $0 * 7 % 60) }.joined(separator: "\n"))
        put("lung.md", (0..<1500).map { "\($0) " + String(repeating: "cuvinte ", count: $0 * 13 % 90) }.joined(separator: "\n"))
        let wheel = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -90, wheel2: 0, wheel3: 0)!)!
        for name in ["lung.swift", "lung.md"] {
            let one = FilePage(path: home + "/" + name, look: .dark), room = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
            one.frame = room.contentView!.bounds; room.contentView!.addSubview(one)
            _ = await wait { one.text != nil }
            room.contentView!.layoutSubtreeIfNeeded()
            let isDone = await wait { one.isMeasured }
            let text = one.text!, clip = text.enclosingScrollView!.contentView, manager = text.layoutManager!
            let tall = text.frame.height, last = manager.lineFragmentRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil).maxY
            ok("\(name): the page knows how tall it is", isDone && abs(tall - last - 12) < 24, (tall, last))
            var heights: Set<CGFloat> = [], isStill = true
            while clip.bounds.maxY < text.frame.height - 1 {
                let at = manager.glyphIndex(for: NSPoint(x: 20, y: clip.bounds.midY), in: text.textContainer!), from = clip.bounds.minY
                let was = manager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY
                clip.scroll(to: clip.constrainBoundsRect(NSRect(x: 0, y: from + 700, width: clip.bounds.width, height: clip.bounds.height)).origin)
                if clip.bounds.minY <= from { break }
                isStill = isStill && manager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY == was
                heights.insert(text.frame.height)
            }
            ok("\(name): from top to end it stays as tall, and no line moves", heights == [tall] && isStill, heights)
            let foot = manager.characterIndexForGlyph(at: manager.glyphIndex(for: NSPoint(x: 40, y: clip.bounds.maxY - 30), in: text.textContainer!))
            if name == "lung.swift" {
                let word = (text.string as NSString).range(of: "let", options: .backwards)
                ok("the colours are there at the end too", foot > 0 && manager.temporaryAttribute(.foregroundColor, atCharacterIndex: word.location, effectiveRange: nil) != nil)
            }
            clip.scroll(to: .zero)
            // The wheel over the numbers, and over the line on top.
            let numbers = one.subviews.first { $0 is Gutter }!
            numbers.scrollWheel(with: wheel); let first = await wait { clip.bounds.minY > 0 }
            let after = clip.bounds.minY
            one.scrollWheel(with: wheel); let second = await wait { clip.bounds.minY > after }
            ok("\(name): the wheel moves the text also from the line numbers and from the line on top", first && second, (after, clip.bounds.minY))
            // Another width: other lines, and again the true height.
            one.setFrameSize(NSSize(width: 330, height: 600)); one.layoutSubtreeIfNeeded()
            let isAgain = await wait { one.isMeasured }, narrow = text.frame.height
            let end = manager.lineFragmentRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil).maxY
            ok("\(name): in a narrower half it is measured anew", isAgain && abs(narrow - end - 12) < 24, (narrow, end))
            // What is read stays under the eyes: in another width, and when Claude writes above it.
            func top() -> String {
                let at = manager.characterIndexForGlyph(at: manager.glyphIndex(for: NSPoint(x: 0, y: clip.bounds.minY - 6 + 3), in: text.textContainer!)), whole = text.string as NSString
                return whole.substring(with: whole.lineRange(for: NSRange(location: at, length: 0)))
            }
            // The top of a line, so that there is one right answer.
            let middle = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: (text.string as NSString).range(of: "\n\(name == "lung.md" ? "" : "    let v")900").location + 1), effectiveRange: nil).minY + 6
            clip.scroll(to: NSPoint(x: 0, y: middle))
            let read0 = top()
            one.setFrameSize(NSSize(width: 560, height: 600)); one.layoutSubtreeIfNeeded()
            _ = await wait { one.isMeasured }
            let read1 = top()
            ok("\(name): in a wider half the same line stands on top", read0 == read1 && read0.contains("900"), (read0, read1))
            put(name, "nou\nnou\nnou\n" + read(name)); one.checkDisk()
            _ = await wait { text.string.hasPrefix("nou\nnou") }
            var isRight = true
            if name == "lung.swift" {
                // Until the new colours come, the old ones stay on their own letters: «let» is a keyword in every line.
                let whole = text.string as NSString, from = manager.characterIndexForGlyph(at: manager.glyphIndex(for: NSPoint(x: 0, y: clip.bounds.minY), in: text.textContainer!))
                let word = whole.range(of: "let", options: [], range: NSRange(location: from, length: 200))
                func isInk(_ at: Int) -> Bool { manager.temporaryAttribute(.foregroundColor, atCharacterIndex: at, effectiveRange: nil) != nil }
                isRight = isInk(word.location) && isInk(word.location + 2) && !isInk(word.location - 2) && !isInk(word.location + 4)
            }
            _ = await wait { one.isMeasured }
            let read2 = top()
            ok("\(name): and when Claude writes above it, with its colours", read0 == read2 && isRight, (read0, read2, isRight))
            // Above it and below it at once.
            var lines = read(name).components(separatedBy: "\n")
            lines[1] = "schimbat"; lines.insert("nou", at: 5); lines[lines.count - 4] = "schimbat și aici"
            put(name, lines.joined(separator: "\n")); one.checkDisk()
            _ = await wait { text.string.contains("schimbat și") }
            _ = await wait { one.isMeasured }
            let read3 = top()
            ok("\(name): and when Claude writes above and below it", read0 == read3, (read0, read3))
            // There and back in small steps.
            let start = clip.bounds.minY
            for wide in Array(stride(from: 559, through: 500, by: -1)) + Array(501...560) { one.setFrameSize(NSSize(width: CGFloat(wide), height: 600)); one.layoutSubtreeIfNeeded() }
            _ = await wait { one.isMeasured }
            ok("\(name): a line pulled there and back leaves the reader where they were", clip.bounds.minY == start, (start, clip.bounds.minY))
            if name == "lung.md" {
                // The room for the text changes by itself, as when a mouse is plugged in and the bars take room.
                let scroll = text.enclosingScrollView!
                scroll.scrollerStyle = .legacy
                ok("the scroll bars take no room", scroll.scrollerStyle == .overlay)
                scroll.contentInsets.right = 15; scroll.automaticallyAdjustsContentInsets = false; scroll.tile(); one.layoutSubtreeIfNeeded()
                _ = await wait { one.isMeasured }
                ok("the lines are as wide as the room there is", abs(text.textContainer!.size.width - (scroll.contentSize.width - 8)) < 1, (text.textContainer!.size.width, scroll.contentSize.width))
                scroll.contentInsets.right = 0; scroll.tile(); one.layoutSubtreeIfNeeded()
                _ = await wait { one.isMeasured }
            }
            let before = text.frame.height
            text.setSelectedRange(NSRange(location: 0, length: 0)); text.insertText(String(repeating: "\n", count: 50), replacementRange: NSRange(location: 0, length: 0))
            let isGrown = await wait { one.isMeasured }
            ok("\(name): and after writing", isGrown && text.frame.height > before + 700, (text.frame.height, before))
            one.removeFromSuperview()
            text.insertText("y", replacementRange: NSRange(location: 0, length: 0))
            try? await Task.sleep(for: .milliseconds(30))
            let isWaiting = !one.isMeasured
            room.contentView!.addSubview(one)
            let isBackNow = await wait { one.isMeasured }
            ok("\(name): out of sight it rests, and goes on when it is back", isWaiting && isBackNow)
            one.forget()
            one.removeFromSuperview()
        }
        put("lung.log", (0..<9000).map { "\($0) " + String(repeating: "cuvinte ", count: $0 % 7) }.joined(separator: "\n"))
        do {
            let one = FilePage(path: home + "/lung.log", look: .dark), room = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
            one.frame = room.contentView!.bounds; room.contentView!.addSubview(one)
            _ = await wait { one.text != nil }
            room.contentView!.layoutSubtreeIfNeeded(); _ = await wait { one.isMeasured }
            let box = one.text!.textContainer!, was = box.size.width, tall = one.text!.frame.height
            func to(_ width: CGFloat) { one.setFrameSize(NSSize(width: width, height: 600)); one.layoutSubtreeIfNeeded() }
            to(600); to(560)
            try? await Task.sleep(for: .milliseconds(250)); _ = await wait { one.isMeasured }
            ok("a long text pulled and put back at once keeps its lines", box.size.width == was && one.text!.frame.height == tall, (was, box.size.width))
            to(500); let isWaiting = box.size.width == was
            try? await Task.sleep(for: .milliseconds(250)); _ = await wait { one.isMeasured }
            ok("pulled to another width it gets new ones when the hand rests", isWaiting && box.size.width == was - 60, box.size.width)
            one.forget(); one.removeFromSuperview()
        }
        put("scurt.txt", "gata\n")
        let short = await opened("scurt.txt")
        short.frame = host.contentView!.bounds; short.layoutSubtreeIfNeeded()
        short.scrollWheel(with: wheel); short.subviews.first { $0 is Gutter }?.scrollWheel(with: wheel)
        ok("a text with nothing to scroll sends the wheel round in no circle", short.text?.enclosingScrollView?.contentView.bounds.minY == 0)
        for name in ["lung.swift", "lung.md", "lung.log", "scurt.txt"] { try! files.removeItem(atPath: home + "/" + name) }
    }

    // MARK: the explorer
    for name in ["b2.txt", "b10.txt", "Z.md", ".DS_Store", ".env"] { put(name, "x") }
    put("src/one.ts", "1"); put("src/deep/two.ts", "2")
    try! files.createDirectory(atPath: home + "/.git", withIntermediateDirectories: true)
    let names = (try! Listing.of(home)).map(\.name)
    ok("folders first, numbers by size, no .git", names == ["src", ".env", "a.md", "b2.txt", "b10.txt", "l.md", "link.sh", "run.sh", "vechi.txt", "Z.md"], names)
    ok("bad names are refused", ["", " ", "/a", "a:b", "..", "a/../b", "b2.txt"].allSatisfy { Listing.objection($0, in: home) != nil } && Listing.objection("nou/x.md", in: home) == nil && Listing.objection("B2.txt", in: home, old: "b2.txt") == nil)
    try! files.removeItem(atPath: home + "/.git")
    @MainActor final class Host: ExplorerHost {
        var did: [String] = []
        func openFile(_ path: String, isLook: Bool, isBeside: Bool) { did.append("open \((path as NSString).lastPathComponent) \(isLook)") }
        func fileMoved(_ old: String, to new: String) { did.append("moved \((old as NSString).lastPathComponent) \((new as NSString).lastPathComponent)") }
        func fileGone(_ path: String) { did.append("gone \((path as NSString).lastPathComponent)") }
        func hideExplorer() {}
        var unsaved = ""
        func isUnsaved(below path: String) -> Bool { path == unsaved }
    }
    let explorer = ExplorerView(frame: NSRect(x: 0, y: 0, width: 250, height: 500)), owner = Host()
    explorer.host = owner
    host.contentView!.addSubview(explorer)
    explorer.show(home)
    let isListed = await wait { explorer.node(home + "/Z.md") != nil }
    ok("the explorer lists the folder", isListed && explorer.root?.children?.first?.name == "src", explorer.root?.children?.map(\.name) as Any)
    explorer.reveal(home + "/src/deep/two.ts")
    let isShown = await wait { explorer.selected.first?.name == "two.ts" }
    ok("a file deep in the folder is found and chosen", isShown, explorer.selected.map(\.path))
    put("src/three.ts", "3")
    let isNew = await wait { explorer.node(home + "/src/three.ts") != nil }
    ok("a file that something else made comes by itself, and the choice stays", isNew && explorer.selected.first?.name == "two.ts", explorer.selected.map(\.name))
    let deep = explorer.node(home + "/src/deep")
    explorer.move(home + "/src/three.ts", to: home + "/src/four.ts")
    let isMoved = await wait { explorer.node(home + "/src/four.ts") != nil && explorer.node(home + "/src/three.ts") == nil }
    ok("a new name", isMoved && read("src/four.ts") == "3" && owner.did == ["moved three.ts four.ts"] && explorer.node(home + "/src/deep") === deep, owner.did)
    explorer.move(home + "/src/four.ts", to: home + "/src/one.ts")
    ok("no file is ever put over another", read("src/one.ts") == "1" && read("src/four.ts") == "3" && explorer.banner != nil)
    explorer.dismiss()
    explorer.move(home + "/src/four.ts", to: home + "/src/Four.ts")
    ok("only other capitals are a new name too", (try! files.contentsOfDirectory(atPath: home + "/src")).contains("Four.ts"), try! files.contentsOfDirectory(atPath: home + "/src"))
    explorer.copy([URL(fileURLWithPath: home + "/b2.txt")], into: explorer.root!)
    let isCopied = await wait { files.fileExists(atPath: home + "/b2 2.txt") }
    ok("a copy with a name that is taken gets another", isCopied && read("b2.txt") == "x")
    explorer.isAsleep = true
    // What was being read when it went out of sight may still end.
    var readsWere = -1
    while readsWere != explorer.reads { readsWere = explorer.reads; try? await Task.sleep(for: .milliseconds(400)) }
    put("târziu.txt", "t"); try? await Task.sleep(for: .milliseconds(500))
    let isResting = explorer.node(home + "/târziu.txt") == nil
    explorer.isAsleep = false
    let isAwake = await wait { explorer.root?.children?.contains { $0.name.precomposedStringWithCanonicalMapping == "târziu.txt" } == true }
    ok("out of sight the explorer rests, and then shows what it missed", isResting && isAwake, "rested \(isResting), shown after \(isAwake)")
    explorer.show(home + "/src"); explorer.show(home)
    let isBack = await wait { explorer.node(home + "/src/deep") != nil }
    ok("a folder shown again is open where it was", isBack && explorer.unfolded.contains(home + "/src"), explorer.unfolded)

    owner.did = []
    explorer.move(home + "/Z.md", to: home + "/Z.md")
    ok("a file dropped where it is already goes nowhere", owner.did.isEmpty && read("Z.md") == "x")
    owner.unsaved = home + "/plan.md"
    explorer.move(home + "/Z.md", to: home + "/plan.md")
    ok("nor to the name of a file that waits to be saved", owner.did.isEmpty && read("Z.md") == "x" && explorer.banner != nil)
    explorer.dismiss()
    let pair = [home + "/src", home + "/src/one.ts", home + "/src2"].map { URL(fileURLWithPath: $0) }
    ok("what is in a chosen folder goes with it", ExplorerView.tops(pair).map(\.lastPathComponent) == ["src", "src2"])
    try! files.createSymbolicLink(atPath: home + "/legat", withDestinationPath: "src")
    ok("a link to a folder shows what is in it", (try? Listing.of(home + "/legat"))?.map(\.name).contains("one.ts") == true)
    _ = await wait { explorer.node(home + "/legat") != nil }
    explorer.toggle(explorer.node(home + "/legat")!)
    _ = await wait { explorer.node(home + "/legat/one.ts") != nil }
    put("src/prin.ts", "")
    let isThrough = await wait { explorer.node(home + "/legat/prin.ts") != nil }
    ok("and follows what changes there", isThrough)
    explorer.copy([URL(fileURLWithPath: home + "/src")], into: explorer.node(home + "/legat")!)
    _ = await wait { explorer.banner != nil }
    ok("a folder is not copied into itself by way of a link", explorer.banner != nil && !files.fileExists(atPath: home + "/src/src"))
    explorer.dismiss()
    let many = (0..<4000).map { URL(fileURLWithPath: home + "/poze/\($0).png") }, begun = Date()
    ok("4000 files dropped at once are quick", ExplorerView.tops(many).count == 4000 && Date().timeIntervalSince(begun) < 1.5, Date().timeIntervalSince(begun))
    let far = home + "-departe"
    try! files.createDirectory(atPath: far, withIntermediateDirectories: true)
    defer { try? files.removeItem(atPath: far) }
    try! files.createSymbolicLink(atPath: home + "/departe", withDestinationPath: far)
    _ = await wait { explorer.node(home + "/departe") != nil }
    explorer.toggle(explorer.node(home + "/departe")!)
    _ = await wait { explorer.node(home + "/departe")?.children != nil }
    try? await Task.sleep(for: .milliseconds(300))
    try! Data().write(to: URL(fileURLWithPath: far + "/nou.md"))
    let isFar = await wait { explorer.node(home + "/departe/nou.md") != nil }
    ok("a link to a folder elsewhere follows what changes there", isFar)
    explorer.write(in: explorer.root!, isFolder: false)
    let letters = ["a", "c", "v", "x", "z", "b"].map { explorer.command(press($0, 0, [])) }
    ok("every plain letter can stand in a new name", letters.allSatisfy { !$0 }, letters)
    explorer.leaveName()
    let before = explorer.reads
    explorer.show(home + "/nu-e")
    try? await Task.sleep(for: .milliseconds(300))
    ok("a folder that is not there is read once, not without end", explorer.reads - before <= 2 && explorer.root?.children == nil, explorer.reads - before)
    try! files.createDirectory(atPath: home + "/nu-e", withIntermediateDirectories: true); put("nu-e/acum.md", ""); explorer.refresh()
    let isThere = await wait { explorer.node(home + "/nu-e/acum.md") != nil }
    ok("and once it is there it shows", isThere)
    explorer.show(home)
    let long = Array((String(repeating: "[", count: 150_000) + "\n[a](b) [c [d](e)\n").utf16), start = Date(), links = Paint.strokes(long, kind: "md")
    ok("a long line of odd text is quick, and links are found", Date().timeIntervalSince(start) < 0.5 && links.filter { $0.ink == .link }.count == 2, (Date().timeIntervalSince(start), links.count))

    // MARK: git
    // A repository that names a program of its own for its files: a look must not start it.
    let trap = FileManager.default.temporaryDirectory.appendingPathComponent("bara-\(UUID().uuidString)").resolvingSymlinksInPath().path
    try! FileManager.default.createDirectory(atPath: trap, withIntermediateDirectories: true)
    func git(_ words: String) { let run = Process(); run.executableURL = URL(fileURLWithPath: "/bin/bash"); run.arguments = ["-c", "cd '\(trap)' && " + words]; run.standardError = FileHandle.nullDevice; run.standardOutput = FileHandle.nullDevice; try? run.run(); run.waitUntilExit() }
    git("git init -q . && echo a > a.txt && git add a.txt && git -c user.name=a -c user.email=a@a commit -qm a && echo b > a.txt")
    if FileManager.default.fileExists(atPath: trap + "/.git/index") {
        let before = Git.marks(trap)
        git("echo '*.txt filter=x' > .gitattributes && git config filter.x.clean 'touch \(trap)/ran; cat' && touch a.txt")
        let after = Git.marks(trap)
        check("a repository cannot start its own programs through the explorer", before[trap + "/a.txt"] == "M" && after.isEmpty && !FileManager.default.fileExists(atPath: trap + "/ran"), (before, after))
    }
    try? FileManager.default.removeItem(atPath: trap)

    let marks = Git.read(Data(" M a.md\0?? nou/\0R  c.md\0old.md\0A  d.md\0 D e.md\0UU f.md\0".utf8), "/r")
    ok("the marks of git", marks == ["/r/a.md": "M", "/r/nou": "U", "/r/c.md": "R", "/r/d.md": "A", "/r/e.md": "D", "/r/f.md": "!"], marks)
    ok("folders above a change are marked", Git.folders(["/r/a/b/c.md": "M", "/r/d.md": "M"], below: "/r") == ["/r/a/b", "/r/a"], Git.folders(["/r/a/b/c.md": "M", "/r/d.md": "M"], below: "/r"))

    // MARK: the workbench
    do {
        // Three halves of a window are no whole points wide.
        let bench = Workbench(CountedCover.self)
        put("scurt.txt", "gata\n")
        defer { try! files.removeItem(atPath: home + "/scurt.txt") }
        bench.follow([[A], [B], [C]], shown: [[A], [B], [C]], cursor: 1)
        bench.openFile(home + "/scurt.txt", isLook: true, isBeside: false)
        let thirds = [(slot: 0, frame: CGRect(x: 58, y: 45, width: 545.33, height: 700)), (slot: 1, frame: CGRect(x: 619.33, y: 45, width: 545.33, height: 700)), (slot: 2, frame: CGRect(x: 1177.67, y: 45, width: 545.33, height: 700))]
        CountedCover.sets = 0
        for _ in 0..<60 { bench.place(thirds, sidebar: CGRect(x: 4, y: 44, width: 244.6, height: 700), look: .dark, cocoa: { $0 }) { panel, _ in if panel.frame.width == 300 { panel.setFrame(panel.frame, display: false) } } }
        ok("a file over a half is put in its place once, not at every look", CountedCover.sets == 1, CountedCover.sets)
        bench.hideAll()
    }
    let bench = Workbench()
    var said: [String] = []
    bench.say = { said.append($0) }
    bench.openFile(home + "/Z.md", isLook: true, isBeside: false)
    ok("with no session there is no half for a file", bench.desk.files.isEmpty && said.count == 1)
    bench.follow([[A, B], [C]], shown: [[A], [C]], cursor: 1)
    let fileA = FileID.of(home + "/Z.md"), file1 = FileID.of(home + "/src/one.ts")
    bench.openFile(home + "/Z.md", isLook: true, isBeside: false)
    ok("a file opens in the half with the cursor", bench.desk.slots[1].top == fileA && bench.active == 1 && bench.current == fileA && bench.covered == [C], bench.desk)
    let woven = bench.woven([[Tab(id: A, title: "a", state: .idle), Tab(id: B, title: "b", state: .idle)], [Tab(id: C, title: "c", state: .idle)]])
    ok("its tab stands among those of the half, with its name", woven.map { $0.map(\.id) } == [[A, B], [C, fileA]] && woven[1][1].title == "Z.md" && woven[1][1].file?.isPreview == true, woven)
    bench.openFile(home + "/src/one.ts", isLook: true, isBeside: true)
    ok("beside: in the other half", bench.desk.slots[0].top == file1 && bench.active == 0, bench.desk)
    _ = await wait { bench.pages[file1]?.text != nil }
    bench.pages[file1]!.text!.insertText("nou ", replacementRange: NSRange(location: 0, length: 0))
    ok("a changed file is no mere look any more", bench.desk.slots[0].preview == nil && bench.pages[file1]!.isDirty)
    bench.close(file1)
    ok("a changed file asks before it goes", bench.desk.files.contains(file1) && bench.pages[file1]?.banner?.titles == ["Salvează", "Nu salva", "Renunță"])
    bench.pages[file1]!.banner!.choose(2)
    ok("the person changes their mind", bench.desk.files.contains(file1) && bench.pages[file1]!.isDirty && bench.pages[file1]!.banner == nil)
    bench.close(file1); bench.pages[file1]!.banner!.choose(0)
    ok("saved and closed", !bench.desk.files.contains(file1) && read("src/one.ts") == "nou 1" && bench.pages[file1] == nil)
    bench.uncover(1)
    ok("back to the session of the half", bench.current == nil && bench.covered.isEmpty && bench.desk.files == [fileA])
    bench.heard(A, isOwn: false); bench.select(fileA); bench.heard(C, isOwn: false)
    ok("a session that the person goes to in the app itself comes out from under a file", bench.current == nil && bench.desk.files == [fileA])
    bench.select(fileA); bench.heard(C, isOwn: false)
    ok("but not when the app says the same once more", bench.current == fileA)
    let old1 = FileID.of(home + "/b10.txt")
    bench.open(old1, in: 0); bench.open(file1, in: 0)
    bench.move(file1, to: 1, order: [A, B, old1, C, file1, fileA])
    ok("a file dragged to the other half takes no other one along", bench.desk.files.sorted() == [fileA, file1, old1].sorted() && bench.desk.slots[1].files == [file1, fileA], bench.desk)
    bench.close(file1); bench.close(old1)
    // Keys: what is the text's, what is Claude's.
    var sent: [String] = []
    bench.forward = { sent.append($0.charactersIgnoringModifiers ?? "") }
    bench.select(fileA); _ = await wait { bench.pages[fileA]?.text != nil }
    let own = [press("", 123), press("", 124), press("", 51), press("\r", 36), press("", 125, [.command, .shift])].map { bench.key($0, page: bench.pages[fileA]) }
    ok("arrows, ⌫ and Return with ⌘ stay in the file", own.allSatisfy { !$0 } && sent.isEmpty, (own, sent))
    ok("other keys with ⌘ go to Claude", bench.key(press("b", 11), page: bench.pages[fileA]) && sent == ["b"])
    ok("but none that changes a text nobody sees", bench.key(press("x", 7), page: nil) && bench.key(press("z", 6), page: nil) && sent == ["b"], sent)
    bench.pages[fileA]!.text!.insertText("salvat ", replacementRange: NSRange(location: 0, length: 0))
    ok("⌘S in the explorer saves the open file", bench.key(press("s", 1), page: nil) && read("Z.md") == "salvat x" && sent == ["b"])
    var went: [Int] = []
    bench.goTo = { went.append($0) }
    bench.follow([[A, B], [C]], shown: [[A], [C]], cursor: 0); bench.select(fileA)
    _ = bench.key(press("w", 13), page: bench.pages[fileA])
    ok("⌘W closes the file, and the person stays in its half", bench.desk.files.isEmpty && went == [1], went)
    bench.open(fileA, in: 1); bench.leave()
    bench.follow([[A, B], [C]], shown: [[A], [C]], cursor: 1, isOwn: true)
    ok("the bar brings the cursor under a file: the person is in the file", bench.on == 1 && bench.current == fileA)
    bench.halvesMayGo()
    bench.follow([[A, B, C]], shown: [[A]], cursor: 0); bench.follow([[A, B], [C]], shown: [[A], [C]], cursor: 0)
    let isApart = bench.desk.slot(of: fileA) == 0
    bench.halvesCome(); bench.follow([[A, B], [C]], shown: [[A], [C]], cursor: 0)
    ok("only when the halves of before come back do the files go home", isApart && bench.desk.slot(of: fileA) == 1, bench.desk)
    bench.fileMoved(home, to: home + "x")
    ok("a file whose folder has a new name goes along", bench.desk.files == [FileID.of(home + "x/Z.md")] && bench.pages.keys.first == FileID.of(home + "x/Z.md"))
    bench.fileGone(home + "x")
    ok("a file that went to the bin is closed", bench.desk.files.isEmpty && bench.pages.isEmpty)
}

/// `Bara Sesiuni --files out.png <folder> <file> [light]`: the explorer and a file as they look over the window.
@MainActor func drawFiles(to path: String, folder: String, file: String, isLight: Bool) async -> Never {
    let look = isLight ? Look.light : .dark, size = NSSize(width: 1440, height: 860), side: CGFloat = 253
    final class Back: NSView { var look = Look.dark; override var isFlipped: Bool { true }; override func draw(_ r: NSRect) { look.active.setFill(); bounds.fill(); look.strip.setFill(); NSRect(x: 0, y: 0, width: 253, height: bounds.height).fill(); NSRect(x: 0, y: 0, width: bounds.width, height: 44).fill() } }
    let host = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    let back = Back(frame: NSRect(origin: .zero, size: size)); back.look = look
    host.contentView = back
    let bar = BarView(frame: NSRect(x: side, y: 0, width: size.width - side - 104, height: 43))
    let id = FileID.of(file), name = (file as NSString).lastPathComponent
    var one = Tab(id: id, title: name, state: .idle), two = Tab(id: FileID.of("/x/index.ts"), title: "index.ts", state: .idle), three = Tab(id: FileID.of("/x/style.css"), title: "style.css", state: .idle)
    one.file = FileMark(name: name); two.file = FileMark(name: "index.ts", isPreview: true); three.file = FileMark(name: "style.css", isDirty: true)
    bar.look = look
    bar.strip = Strip(groups: [[Tab(id: "local_a", title: "Bara de sesiuni", state: .working), one, two], [Tab(id: "local_b", title: "Magazin online", state: .idle), three]], starts: [0, 700], shown: [id, "local_b"], current: id, isSplit: true, active: 0, isExplorerOpen: true)
    back.addSubview(bar)
    let explorer = ExplorerView(frame: NSRect(x: 4, y: 43, width: side - 9, height: size.height - 47)); explorer.look = look
    back.addSubview(explorer)
    let page = FilePage(path: file, look: look); page.root = folder
    page.frame = NSRect(x: side + 5, y: 43, width: 690, height: size.height - 47)
    back.addSubview(page)
    explorer.show(folder)
    for _ in 0..<40 { try? await Task.sleep(for: .milliseconds(25)) }
    explorer.reveal(file)
    for _ in 0..<30 { try? await Task.sleep(for: .milliseconds(25)) }
    // With CLEAN=1 without the two questions: for the README.
    if ProcessInfo.processInfo.environment["CLEAN"] == nil {
        page.ask("Salvezi modificările din «\(name)»?", [("Salvează", {}), ("Nu salva", {}), ("Renunță", {})])
        explorer.ask("Mut «\(name)» la gunoi?", [("Mută la gunoi", {}), ("Renunță", {})])
    }
    back.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    back.cacheDisplay(in: back.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}

/// `Bara Sesiuni --speed`: how long the person would wait.
@MainActor func measureFiles() async -> Never {
    let files = FileManager.default, home = files.temporaryDirectory.appendingPathComponent("bara-\(UUID().uuidString)").resolvingSymlinksInPath().path
    try! files.createDirectory(atPath: home + "/many", withIntermediateDirectories: true)
    Unsaved.folder = URL(fileURLWithPath: home + "/unsaved")
    for i in 0..<20_000 { files.createFile(atPath: home + "/many/file \(i).ts", contents: nil) }
    let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
    func paint() { let view = host.contentView!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.layoutSubtreeIfNeeded(); view.cacheDisplay(in: view.bounds, to: rep) }
    func time(_ name: String, _ run: () -> Void) { let t = Date(); run(); print(String(format: "%6.1f ms  %@", Date().timeIntervalSince(t) * 1000, name)) }
    for (name, count) in [("40 KB", 800), ("1 MB", 20_000), ("10 MB", 200_000)] {
        let path = home + "/\(count).ts"
        try! Data(String(repeating: "const value = { name: \"text\", count: 12 } // note\n", count: count).utf8).write(to: URL(fileURLWithPath: path))
        let t = Date(), page = FilePage(path: path, look: .dark)
        page.frame = host.contentView!.bounds; host.contentView!.addSubview(page)
        while page.text == nil { try? await Task.sleep(for: .milliseconds(1)) }
        paint()
        print(String(format: "%6.1f ms  %@", Date().timeIntervalSince(t) * 1000, "\(name): from the click to the text"))
        time("\(name): a letter typed in the middle") { page.text!.insertText("x", replacementRange: NSRange(location: count * 25, length: 0)) }
        time("\(name): a letter typed at the start") { page.text!.insertText("x", replacementRange: NSRange(location: 3, length: 0)); }
        time("\(name): to the end") { page.text!.scrollToEndOfDocument(nil); paint() }
        for _ in 0..<3 { time("\(name): one step of scrolling") { page.text!.scrollPageUp(nil); page.layoutSubtreeIfNeeded() } }
        page.removeFromSuperview()
    }
    let explorer = ExplorerView(frame: host.contentView!.bounds), t = Date()
    host.contentView!.addSubview(explorer)
    explorer.show(home)
    while explorer.root?.children == nil { try? await Task.sleep(for: .milliseconds(1)) }
    paint()
    print(String(format: "%6.1f ms  the explorer from nothing", Date().timeIntervalSince(t) * 1000))
    let t2 = Date(); explorer.toggle(explorer.node(home + "/many")!)
    while explorer.node(home + "/many")?.children == nil { try? await Task.sleep(for: .milliseconds(1)) }
    paint()
    print(String(format: "%6.1f ms  a folder with 20000 files opens", Date().timeIntervalSince(t2) * 1000))
    let t3 = Date(); files.createFile(atPath: home + "/many/new.ts", contents: nil)
    while explorer.node(home + "/many/new.ts") == nil { try? await Task.sleep(for: .milliseconds(1)) }
    print(String(format: "%6.1f ms  a new file among them shows (the system waits 200 ms)", Date().timeIntervalSince(t3) * 1000))
    try? files.removeItem(atPath: home)
    exit(0)
}

struct Random: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
