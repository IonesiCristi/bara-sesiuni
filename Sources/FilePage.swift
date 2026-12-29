import AppKit
import QuickLookUI

/// A line with a question, inside the page or the explorer: no window comes up, and nothing else stops.
final class Banner: NSView {
    private var runs: [() -> Void] = []
    private let label = NSTextField(wrappingLabelWithString: "")
    private var buttons: [NSButton] = []
    static let gap: CGFloat = 10

    init(_ text: String, look: Look, isTall: Bool = false, _ choices: [(String, () -> Void)]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = look.hover.cgColor
        layer?.borderColor = look.accent.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        label.stringValue = text
        label.font = .systemFont(ofSize: 12.5)
        label.textColor = look.on
        addSubview(label)
        for (i, choice) in choices.enumerated() {
            let button = TouchButton(title: choice.0, target: self, action: #selector(press))
            button.tag = i
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11.5, weight: i == 0 ? .semibold : .regular)
            button.contentTintColor = look.on
            runs.append(choice.1)
            buttons.append(button)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func press(_ button: NSButton) { runs[button.tag]() }
    /// For the tests, and for Return and Escape.
    func choose(_ i: Int) { if runs.indices.contains(i) { runs[i]() } }
    func chooseLast() { choose(runs.count - 1) }
    var titles: [String] { buttons.map(\.title) }

    /// Lays itself out for a width, and says how tall it is.
    func fit(_ width: CGFloat) -> CGFloat {
        let sizes = buttons.map { NSSize(width: max(64, $0.intrinsicContentSize.width + 8), height: 22) }
        let all = sizes.reduce(0) { $0 + $1.width + 6 }
        let isBeside = width - all - 3 * Banner.gap > 200
        let room = isBeside ? width - all - 3 * Banner.gap : width - 2 * Banner.gap
        let tall = ceil(label.sizeThatFits(NSSize(width: room, height: 400)).height)
        label.frame = NSRect(x: Banner.gap, y: Banner.gap, width: room, height: tall)
        var x = isBeside ? width - all - 4 : Banner.gap, y = isBeside ? Banner.gap - 2 : tall + 1.6 * Banner.gap
        for (button, size) in zip(buttons, sizes) {
            if !isBeside, x + size.width > width - Banner.gap, x > Banner.gap { x = Banner.gap; y += 26 }
            button.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
            x += size.width + 6
        }
        return isBeside ? max(tall, 18) + 2 * Banner.gap : y + 22 + Banner.gap
    }
}

/// Works at the first click, also while another app is in front.
final class TouchButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The text itself. Tab, Return and the clipboard do what they do in an editor for code.
final class CodeView: NSTextView {
    /// What one step in is, in this file.
    var step = "    "
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func lines(_ range: NSRange) -> NSRange { (string as NSString).lineRange(for: range) }

    override func insertTab(_ sender: Any?) {
        let picked = selectedRange()
        guard picked.length > 0, (string as NSString).substring(with: picked).contains("\n") else { return insertText(step, replacementRange: picked) }
        change(lines(picked)) { $0.isEmpty ? $0 : self.step + $0 }
    }

    override func insertBacktab(_ sender: Any?) {
        let old = selectedRange(), row = lines(old), size = (string as NSString).length, isOne = !(string as NSString).substring(with: old).contains("\n")
        change(row) { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            return String(line.dropFirst(min(self.step == "\t" ? 4 : self.step.count, line.prefix { $0 == " " }.count)))
        }
        // Within one line the cursor, or what is chosen, stays with its letters.
        let less = size - (string as NSString).length
        if isOne, less > 0 {
            let at = max(row.location, old.location - less)
            setSelectedRange(NSRange(location: at, length: max(at, NSMaxRange(old) - less) - at))
        }
    }

    private func change(_ range: NSRange, _ edit: (String) -> String) {
        let old = (string as NSString).substring(with: range), hasEnd = old.hasSuffix("\n")
        let new = (hasEnd ? String(old.dropLast()) : old).components(separatedBy: "\n").map(edit).joined(separator: "\n") + (hasEnd ? "\n" : "")
        guard new != old, shouldChangeText(in: range, replacementString: new) else { return }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: new, attributes: typingAttributes))
        didChangeText()
        setSelectedRange(NSRange(location: range.location, length: (new as NSString).length - (hasEnd ? 1 : 0)))
    }

    override func insertNewline(_ sender: Any?) {
        let at = selectedRange().location, text = string as NSString, line = text.lineRange(for: NSRange(location: at, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: at - line.location))
        insertText("\n" + before.prefix { $0 == " " || $0 == "\t" }, replacementRange: selectedRange())
    }

    /// With no selection, the whole line, as in an editor.
    override func copy(_ sender: Any?) { wholeLine { super.copy(sender) } }
    override func cut(_ sender: Any?) {
        let isNone = selectedRange().length == 0
        if isNone { setSelectedRange(lines(selectedRange())) }
        super.cut(sender)
    }
    private func wholeLine(_ run: () -> Void) {
        let old = selectedRange()
        guard old.length == 0 else { return run() }
        setSelectedRange(lines(old)); run(); setSelectedRange(old)
    }
    /// Plain letters only: no colours or fonts from elsewhere, and one kind of line end.
    override func paste(_ sender: Any?) {
        guard let words = NSPasteboard.general.string(forType: .string), words.utf8.contains(13) else { return pasteAsPlainText(sender) }
        breakUndoCoalescing()
        insertText(CodeView.plain(words), replacementRange: selectedRange())
        breakUndoCoalescing()
    }
    static func plain(_ words: String) -> String { words.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }

    /// The same for words that are dropped.
    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let words = board.string(forType: .string), words.utf8.contains(13) else { return super.readSelection(from: board, type: type) }
        insertText(CodeView.plain(words), replacementRange: selectedRange())
        return true
    }

    /// Files let go over the text are opened: their paths are never written into it.
    var openFiles: ([String]) -> Void = { _ in }
    static func files(_ info: NSDraggingInfo) -> [URL] { info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    private func answer(_ info: NSDraggingInfo) -> NSDragOperation? {
        let all = CodeView.files(info)
        return all.isEmpty ? nil : all.allSatisfy(\.hasDirectoryPath) ? [] : .copy
    }
    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { answer(info) ?? super.draggingEntered(info) }
    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { answer(info) ?? super.draggingUpdated(info) }
    override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool { CodeView.files(info).isEmpty ? super.prepareForDragOperation(info) : true }
    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let all = CodeView.files(info)
        guard !all.isEmpty else { return super.performDragOperation(info) }
        openFiles(all.filter { !$0.hasDirectoryPath }.map(\.path))
        return true
    }
    override func concludeDragOperation(_ info: NSDraggingInfo?) { if info.map({ CodeView.files($0).isEmpty }) ?? true { super.concludeDragOperation(info) } }
}

/// The numbers of the lines.
/// Its bars lie over the text and take no room, also when the Mac wants them always on screen because a mouse is there:
/// it then changes those of every scroll view by itself.
final class QuietScroll: NSScrollView {
    override var scrollerStyle: NSScroller.Style { get { super.scrollerStyle } set { super.scrollerStyle = .overlay } }
}

final class Gutter: NSView {
    weak var text: CodeView?
    var look = Look.dark
    /// Where each line begins.
    var starts: [Int] = [0]
    override var isFlipped: Bool { true }
    override var clipsToBounds: Bool { get { true } set {} }

    static func width(_ lines: Int) -> CGFloat { CGFloat(max(3, String(lines).count)) * 7.3 + 26 }

    func line(of at: Int) -> Int {
        var (low, high) = (0, starts.count - 1)
        while low < high { let mid = (low + high + 1) / 2; if starts[mid] <= at { low = mid } else { high = mid - 1 } }
        return low
    }

    override func draw(_ dirty: NSRect) {
        look.active.setFill()
        bounds.fill()
        guard let text, let manager = text.layoutManager, let box = text.textContainer else { return }
        let seen = text.visibleRect, letters = (text.string as NSString).length
        let now = line(of: min(text.selectedRange().location, letters))
        func number(_ i: Int, _ y: CGFloat, _ tall: CGFloat) {
            let word = NSAttributedString(string: String(i + 1), attributes: [.font: FilePage.small, .foregroundColor: i == now ? look.on : look.dim])
            let size = word.size()
            word.draw(at: NSPoint(x: bounds.width - 14 - size.width, y: y + (tall - FilePage.gap - size.height) / 2))
        }
        let inset = text.textContainerOrigin.y - seen.minY
        let shown = manager.characterRange(forGlyphRange: manager.glyphRange(forBoundingRect: seen, in: box), actualGlyphRange: nil)
        var i = line(of: shown.location)
        while i < starts.count, starts[i] <= NSMaxRange(shown) {
            if starts[i] >= letters { break }
            let row = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: starts[i]), effectiveRange: nil)
            if row.minY + inset > bounds.height { return }
            number(i, row.minY + inset, row.height)
            i += 1
        }
        // The empty line at the end has no letters of its own.
        if starts.last == letters {
            let row = letters == 0 ? NSRect(x: 0, y: 0, width: 1, height: 18) : manager.extraLineFragmentRect
            if row.height > 0, row.minY + inset < bounds.height, row.maxY + inset > 0 { number(starts.count - 1, row.minY + inset, row.height) }
        }
    }
}

/// One open file, over a half of the window: a text that can be changed, a picture, or whatever the Mac can show.
@MainActor final class FilePage: NSView, NSTextViewDelegate, NSLayoutManagerDelegate {
    enum Body { case loading, text, picture, other, none(String) }

    private(set) var path: String
    /// The folder of the explorer, for the line on top.
    var root: String? { didSet { needsDisplay = true } }
    private(set) var body = Body.loading
    private(set) var isDirty = false { didSet { if isDirty != oldValue { changed() } } }
    private(set) var isGone = false { didSet { if isGone != oldValue { changed(); needsDisplay = true } } }
    /// The marks on the tab are others now.
    var changed: () -> Void = {}
    /// Files were dropped on this one.
    var openFiles: ([String]) -> Void = { _ in }
    var look = Look.dark { didSet { if look != oldValue { dress() } } }

    private var file: TextFile? { didSet { saved = file.map { FilePage.units($0.text) } ?? [] } }
    /// Its letters as they are on the disk.
    private var saved: [UInt16] = []
    private var stamp: DiskStamp?
    /// The file on the disk is newer than the one that was changed here.
    private var isBehind = false
    private(set) var text: CodeView?
    private var scroll: NSScrollView?
    private var gutter: Gutter?
    private var other: NSView?
    private(set) var banner: Banner?
    private var strokes: [Stroke] = []
    private var turn = 0
    private var isReading = false
    private var isFilling = false
    private var keepTimer: Timer?
    private var wantsFocus = false

    static let crumbs: CGFloat = 26
    /// Between two lines.
    static let gap: CGFloat = 3.5
    static let font = NSFont(name: "Menlo", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
    static let small = NSFont(name: "Menlo", size: 11) ?? .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff", "tif", "avif", "ico", "icns"]
    /// Longer files are for other apps.
    static let most: Int64 = 60_000_000

    init(path: String, look: Look) {
        self.path = path
        self.look = look
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        registerForDraggedTypes([.fileURL])
        load()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func dropped(_ info: NSDraggingInfo) -> [String] {
        CodeView.files(info).filter { !$0.hasDirectoryPath }.map(\.path)
    }
    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { dropped(info).isEmpty ? [] : .copy }
    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let all = dropped(info)
        openFiles(all)
        return !all.isEmpty
    }

    private var name: String { (path as NSString).lastPathComponent }
    private var kind: String {
        let low = name.lowercased()
        if low == ".env" || low.hasPrefix(".env.") { return "env" }
        if low == ".gitignore" || low == "dockerfile" { return low.replacingOccurrences(of: ".", with: "") }
        return (low as NSString).pathExtension
    }

    // MARK: Reading

    func load() {
        let path = path, isPicture = FilePage.pictures.contains(kind)
        isReading = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> (Body, TextFile?, NSImage?, DiskStamp?, Unsaved?) in
                guard let stamp = DiskStamp(path) else { return (.none("Fișierul nu mai există."), nil, nil, nil, Unsaved.of(path)) }
                if isPicture, let image = FilePage.picture(path) { return (.picture, nil, image, stamp, nil) }
                guard stamp.size <= FilePage.most else { return (.other, nil, nil, stamp, Unsaved.of(path)) }
                do {
                    let data = try Data(contentsOf: URL(fileURLWithPath: path))
                    if let file = TextFile(data) { return (.text, file, nil, stamp, Unsaved.of(path)) }
                    return (.other, nil, nil, stamp, Unsaved.of(path))
                } catch { return (.none("Nu pot citi fișierul: \(error.localizedDescription)"), nil, nil, stamp, Unsaved.of(path)) }
            }.value
            isReading = false
            guard path == self.path else { return load() }
            // The person began to type meanwhile.
            guard !isDirty else { isBehind = true; return }
            show(found.0, found.1, found.2, found.3, found.4)
        }
    }

    nonisolated private static func picture(_ path: String) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        if path.lowercased().hasSuffix(".gif") { return NSImage(contentsOf: url) }
        // Made ready away from the hand of the person, and no larger than a screen can show.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                          kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 5000] as CFDictionary) else { return NSImage(contentsOf: url) }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private func show(_ next: Body, _ file: TextFile?, _ image: NSImage?, _ stamp: DiskStamp?, _ kept: Unsaved?) {
        self.stamp = stamp
        body = next
        scroll?.removeFromSuperview(); gutter?.removeFromSuperview(); other?.removeFromSuperview()
        (scroll, gutter, other, text) = (nil, nil, nil, nil)
        switch next {
        case _ where kept != nil && kept!.text != file?.text:
            // Whatever became of the file, what the person wrote is not lost. It goes on from the text it began with:
            // so a save sees what changed on the disk since.
            (body, isGone) = (.text, stamp == nil)
            self.file = file ?? TextFile(Data())
            self.file!.text = kept!.base ?? (kept!.stamp == stamp ? file?.text : nil) ?? ""
            (self.stamp, isBehind) = (kept!.stamp, true)
            build(kept!.text)
            isDirty = true
        case .text:
            self.file = file
            build(file!.text)
            if kept != nil { Unsaved.drop(path) }
        case .picture:
            let view = NSImageView()
            view.image = image
            view.imageScaling = .scaleProportionallyDown
            view.animates = true
            other = view
            addSubview(view)
        case .other:
            if stamp?.size ?? 0 > 0, let view = QLPreviewView(frame: .zero, style: .normal) {
                view.autostarts = false
                view.previewItem = URL(fileURLWithPath: path) as NSURL
                other = view
                addSubview(view)
            } else { body = .none("Fișierul e gol sau nu poate fi arătat aici.") }
        case .none, .loading: break
        }
        if let banner { banner.removeFromSuperview(); addSubview(banner) }
        needsLayout = true
        needsDisplay = true
        if wantsFocus { focusBody() }
    }

    private var isWrapped: Bool { ["md", "markdown", "mdx", "txt", "log", "srt", "vtt", ""].contains(kind) || (file?.text.utf8.count ?? 0) > 20_000 && longest > 5000 }
    private var longest = 0

    private func build(_ letters: String) {
        let units = FilePage.units(letters)
        var (start, most) = (0, 0)
        for (i, c) in units.enumerated() where c == 10 { most = max(most, i - start); start = i + 1 }
        longest = max(most, units.count - start)

        let store = NSTextStorage(), manager = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        // No guessing: with gaps in it, the text gets another height at each step, and the page and its scroller jump.
        manager.allowsNonContiguousLayout = false
        // `measure` does it, in small steps.
        manager.backgroundLayoutEnabled = false
        manager.delegate = self
        store.addLayoutManager(manager)
        manager.addTextContainer(box)
        let view = CodeView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: box)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = !isWrapped
        // The lines of a wrapped text get their width from `settle`.
        box.widthTracksTextView = false
        wraps = isWrapped
        laidWidth = 0
        if wraps { view.autoresizingMask = [.width] } else { box.size.width = CGFloat.greatestFiniteMagnitude }
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.usesFontPanel = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.font = FilePage.font
        view.delegate = self
        view.openFiles = { [weak self] in self?.openFiles($0) }
        // One step in, as the file itself does it.
        view.step = FilePage.step(units)
        let around = QuietScroll()
        around.hasVerticalScroller = true
        around.hasHorizontalScroller = !isWrapped
        around.autohidesScrollers = true
        around.scrollerStyle = .overlay
        if wraps { around.horizontalScrollElasticity = .none }
        around.drawsBackground = true
        around.documentView = view
        around.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: around.contentView)
        around.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: around.contentView)
        let numbers = Gutter()
        numbers.text = view
        (text, scroll, gutter) = (view, around, numbers)
        addSubview(around)
        addSubview(numbers)
        dress()
        fill(letters)
        view.setSelectedRange(NSRange(location: 0, length: 0))
    }

    /// All letters in one go: much faster than one after another.
    static func units(_ text: String) -> [UInt16] {
        let text = text as NSString, count = text.length
        return Array(unsafeUninitializedCapacity: count) { room, filled in
            if count > 0 { text.getCharacters(room.baseAddress!, range: NSRange(location: 0, length: count)) }
            filled = count
        }
    }

    static func step(_ units: [UInt16]) -> String {
        var (tabs, twos, fours, isStart, spaces) = (0, 0, 0, true, 0)
        for c in units.prefix(40_000) {
            if c == 10 { (isStart, spaces) = (true, 0); continue }
            guard isStart else { continue }
            if c == 9, spaces == 0 { tabs += 1; isStart = false } else if c == 32 { spaces += 1 } else {
                if spaces == 2 || spaces == 6 { twos += 1 } else if spaces >= 4 { fours += 1 }
                isStart = false
            }
        }
        return tabs > twos + fours ? "\t" : twos > 0 ? "  " : "    "
    }

    /// Puts other letters in, and touches only what differs: the view stays where it was.
    private func fill(_ new: String) {
        guard let text, let store = text.textStorage else { return }
        let (a, b) = (text.string as NSString, new as NSString)
        var head = 0, tail = 0
        let (x, y) = (FilePage.units(text.string), FilePage.units(new)), most = min(x.count, y.count)
        while head < most, x[head] == y[head] { head += 1 }
        while tail < most - head, x[a.length - 1 - tail] == y[b.length - 1 - tail] { tail += 1 }
        // Never through the middle of a letter.
        if head > 0, head < x.count, UTF16.isTrailSurrogate(x[head]) { head -= 1 }
        if tail > 0, UTF16.isTrailSurrogate(x[x.count - tail]) { tail -= 1 }
        // The lines the person reads stay under their eyes, also when Claude writes above them.
        var top = place()
        if let one = top, one.at >= head {
            top!.at = one.at >= a.length - tail ? one.at + b.length - a.length : FilePage.again(one.at, of: a, in: b, from: head, to: b.length - tail)
        }
        isFilling = true
        store.replaceCharacters(in: NSRange(location: head, length: a.length - head - tail),
                                with: NSAttributedString(string: b.substring(with: NSRange(location: head, length: b.length - head - tail)), attributes: [.font: FilePage.font, .foregroundColor: look.on]))
        isFilling = false
        painted = nil
        // The colours have moved along with their letters; the strokes that are known belong to the old text.
        isFresh = false
        hold(top)
        // The steps back would now lead to wrong places.
        steps.removeAllActions()
        text.breakUndoCoalescing()
        count(y)
    }

    /// Where the line with the letter `at` of the old text stands in the new one, when something changed before it and
    /// after it: looked for together with the lines that follow, then alone. Else about where it was.
    private static func again(_ at: Int, of a: NSString, in b: NSString, from head: Int, to foot: Int) -> Int {
        let line = a.lineRange(for: NSRange(location: min(at, a.length), length: 0)), into = at - line.location
        for count in [6, 3, 1] {
            var part = line
            for _ in 1..<count where NSMaxRange(part) < a.length { part = NSUnionRange(part, a.lineRange(for: NSRange(location: NSMaxRange(part), length: 0))) }
            part.length = min(part.length, 4000)
            let words = a.substring(with: part)
            guard !words.isEmpty else { continue }
            let from = max(0, head - part.length), to = min(b.length, foot + part.length), middle = min(max(from, line.location), to)
            let before = b.range(of: words, options: [.literal, .backwards], range: NSRange(location: from, length: min(to, middle + part.length) - from))
            let after = b.range(of: words, options: .literal, range: NSRange(location: middle, length: to - middle))
            let found = [before, after].filter { $0.location != NSNotFound }.min { abs($0.location - line.location) < abs($1.location - line.location) }
            if let found { return found.location + into }
        }
        return min(at, foot)
    }

    // MARK: Colours and numbers

    func layoutManager(_ manager: NSLayoutManager, lineSpacingAfterGlyphAt at: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat { FilePage.gap }

    private func count(_ units: [UInt16]) {
        var starts = [0]
        for (i, c) in units.enumerated() where c == 10 { starts.append(i + 1) }
        gutter?.starts = starts
        needsLayout = true
        gutter?.needsDisplay = true
        turn += 1
        isFresh = false
        painted = nil
        kept = nil
        measureSoon()
        let mine = turn, kind = kind
        Task {
            let found = await Task.detached(priority: .userInitiated) { Paint.strokes(units, kind: kind) }.value
            guard mine == turn else { return }
            strokes = found
            isFresh = true
            painted = nil
            colour()
        }
    }
    /// The strokes belong to the letters as they are now.
    private var isFresh = false

    private static let inks: [Bool: [Ink: NSColor]] = [
        true: [.keyword: .hex(0x569cd6), .string: .hex(0xce9178), .number: .hex(0xb5cea8), .comment: .hex(0x6a9955), .type: .hex(0x4ec9b0), .key: .hex(0x9cdcfe),
               .tag: .hex(0x569cd6), .heading: .hex(0x569cd6), .strong: .hex(0xe8c07d), .link: .hex(0x4ec9b0)],
        false: [.keyword: .hex(0x0000ff), .string: .hex(0xa31515), .number: .hex(0x098658), .comment: .hex(0x008000), .type: .hex(0x267f99), .key: .hex(0x0451a5),
                .tag: .hex(0x800000), .heading: .hex(0x800000), .strong: .hex(0x7a4b00), .link: .hex(0x267f99)],
    ]

    // MARK: How tall it is

    private var measuring: Timer?
    /// How many letters stand on their lines.
    private var lined = 0
    /// Every line has its place: the page has its true height.
    var isMeasured: Bool { measuring == nil && settling == nil && !isUnmeasured }
    /// It waits until the page is on screen: out of sight it has no width.
    private var isUnmeasured = false

    /// Puts all lines in their places. A common file at once; a big one in steps so short that no scroll waits for them.
    private func measureSoon() {
        measuring?.invalidate()
        measuring = nil
        lined = 0
        isUnmeasured = window == nil
        guard !isUnmeasured else { return }
        let next = Timer(timeInterval: 0.004, repeats: true) { [weak self] one in
            MainActor.assumeIsolated { if let self { self.measure(0.004) } else { one.invalidate() } }
        }
        measuring = next
        RunLoop.main.add(next, forMode: .common)
    }

    /// Lines must stand up to this point of the page, or up to this letter, before anybody asks for them. Asked by
    /// letters: asked for a place on the page, a long text takes ten times as long.
    private func reach(_ y: CGFloat, letter: Int = 0) {
        guard let text, let manager = text.layoutManager else { return }
        let all = (text.string as NSString).length
        while true {
            let next = manager.firstUnlaidCharacterIndex()
            guard next < all else { return }
            if next > letter, next > 0, manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: next - 1), effectiveRange: nil, withoutAdditionalLayout: true).maxY > y { return }
            manager.ensureLayout(forCharacterRange: NSRange(location: next, length: min(20_000, all - next)))
            if manager.firstUnlaidCharacterIndex() <= next { return }
        }
    }

    /// The letter at the top of what is seen, and how far its line stands from there. Nil at the very top.
    private func place() -> (at: Int, off: CGFloat)? {
        guard let text, let manager = text.layoutManager, let box = text.textContainer, let clip = scroll?.contentView, clip.bounds.minY > 0, manager.numberOfGlyphs > 0 else { return nil }
        reach(clip.bounds.maxY)
        let glyph = manager.glyphIndex(for: NSPoint(x: 0, y: clip.bounds.minY - text.textContainerOrigin.y), in: box)
        return (manager.characterIndexForGlyph(at: glyph), manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY - clip.bounds.minY)
    }

    private func hold(_ place: (at: Int, off: CGFloat)?) {
        guard let place, let text, let manager = text.layoutManager, let scroll else { return }
        let all = (text.string as NSString).length
        guard all > 0 else { return }
        let at = min(place.at, all - 1)
        reach(0, letter: at)
        let y = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: at), effectiveRange: nil).minY - place.off
        let clip = scroll.contentView, foot = y + clip.bounds.height
        reach(foot)
        // `measure` finds the true height; until then only room enough for this place.
        if text.frame.height < foot { text.setFrameSize(NSSize(width: text.frame.width, height: foot)) }
        clip.scroll(to: clip.constrainBoundsRect(NSRect(x: clip.bounds.minX, y: y, width: clip.bounds.width, height: clip.bounds.height)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// A wrapped text gets lines of this width.
    private func settle(_ width: CGFloat) {
        settling?.invalidate()
        settling = nil
        guard let text, let box = text.textContainer else { return }
        // As long as nobody scrolls it is the same letter through a whole drag: else each step would lose a row.
        let top = laidWidth > 0 ? kept.flatMap { $0.y == scroll?.contentView.bounds.minY ? $0.place : nil } ?? place() : nil
        laidWidth = width
        box.size = NSSize(width: max(20, width - 2 * text.textContainerInset.width), height: CGFloat.greatestFiniteMagnitude)
        painted = nil
        hold(top)
        kept = top.flatMap { one in scroll.map { (one, $0.contentView.bounds.minY) } }
        measureSoon()
        colour()
    }
    private var kept: (place: (at: Int, off: CGFloat), y: CGFloat)?
    private var wraps = false
    private var laidWidth: CGFloat = 0
    private var settling: Timer?

    private func measure(_ time: TimeInterval) {
        guard let text, let manager = text.layoutManager, window != nil else {
            measuring?.invalidate()
            measuring = nil
            isUnmeasured = text != nil
            return
        }
        guard scroll?.frame.width ?? 0 > 0 else { return }
        let all = (text.string as NSString).length, end = Date().addingTimeInterval(time)
        lined = max(lined, manager.firstUnlaidCharacterIndex())
        while lined < all, Date() < end {
            manager.ensureLayout(forCharacterRange: NSRange(location: lined, length: min(4000, all - lined)))
            lined = max(lined + min(4000, all - lined), manager.firstUnlaidCharacterIndex())
        }
        guard lined >= all else { return }
        measuring?.invalidate()
        measuring = nil
        text.sizeToFit()
        gutter?.needsDisplay = true
    }

    /// What has its colours already.
    private var painted: NSRange?

    /// Only what is on screen, and a good piece around it: most steps of a scroll then find nothing to do.
    private func colour() {
        guard let text, let manager = text.layoutManager, let box = text.textContainer else { return }
        let letters = (text.string as NSString).length
        guard letters > 0 else { return }
        // A page that comes on screen has no lines yet.
        let view = text.visibleRect
        reach(view.maxY)
        guard isFresh else { return }
        func range(_ more: CGFloat) -> NSRange {
            let glyphs = manager.glyphRange(forBoundingRectWithoutAdditionalLayout: view.insetBy(dx: 0, dy: -more), in: box)
            return NSIntersectionRange(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), NSRange(location: 0, length: letters))
        }
        let now = range(0)
        if let painted, NSIntersectionRange(painted, now) == now { return }
        let seen = range(max(600, view.height))
        painted = seen
        manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: seen)
        let inks = FilePage.inks[look == .dark]!
        var (low, high) = (0, strokes.count)
        while low < high { let mid = (low + high) / 2; if strokes[mid].end <= seen.location { low = mid + 1 } else { high = mid } }
        while low < strokes.count, strokes[low].at < NSMaxRange(seen) {
            let one = NSIntersectionRange(NSRange(location: strokes[low].at, length: strokes[low].end - strokes[low].at), seen)
            if one.length > 0 { manager.addTemporaryAttribute(.foregroundColor, value: inks[strokes[low].ink]!, forCharacterRange: one) }
            low += 1
        }
    }

    /// The room for the text can change with no change of the page.
    @objc private func resized() { if wraps, let scroll, scroll.contentSize.width != laidWidth { needsLayout = true } }

    @objc private func scrolled() { colour(); gutter?.needsDisplay = true }

    private func dress() {
        needsDisplay = true
        gutter?.look = look
        gutter?.needsDisplay = true
        painted = nil
        guard let text, let scroll else { return }
        appearance = NSAppearance(named: look == .dark ? .darkAqua : .aqua)
        scroll.backgroundColor = look.active
        text.backgroundColor = look.active
        text.textColor = look.on
        text.insertionPointColor = look.on
        text.typingAttributes = [.font: FilePage.font, .foregroundColor: look.on]
        text.selectedTextAttributes = [.backgroundColor: look == .dark ? NSColor.hex(0x264f78) : NSColor.hex(0xadd6ff)]
        colour()
    }

    // MARK: Writing

    private let steps = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { steps }

    func textDidChange(_ note: Notification) {
        guard !isFilling, let text else { return }
        // They write on: Return is a new line again.
        takesReturn = false
        let now = FilePage.units(text.string)
        isDirty = now != saved || isGone
        count(now)
        keepTimer?.invalidate()
        // What is not saved outlives the bar.
        keepTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.keep() } }
    }

    func textViewDidChangeSelection(_ note: Notification) { gutter?.needsDisplay = true }

    /// Puts what is not saved in a safe place, now.
    func keep() {
        keepTimer?.invalidate()
        guard case .text = body, let text else { return }
        if isDirty { Unsaved(path: path, text: text.string, stamp: stamp, base: file?.text).keep() } else { Unsaved.drop(path) }
    }

    /// Returns whether it is on the disk now. `isNew`: in UTF-8, whatever it was.
    @discardableResult func save(isSure: Bool = false, isNew: Bool = false) -> Bool {
        guard case .text = body, let text, var next = file else { return !isDirty }
        guard isDirty || isGone else { return true }
        let now = DiskStamp(path)
        if now != nil, isBehind || now != stamp {
            // The other one may have changed only its time.
            let there = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap(TextFile.init)
            if !isSure, there.map({ FilePage.units($0.text) }) != saved {
                ask("Fișierul s-a schimbat între timp pe disc. Ce păstrez?", [
                    ("Ce am scris eu", { [weak self] in self?.dismiss(); self?.save(isSure: true) }),
                    ("Ce e pe disc", { [weak self] in self?.dismiss(); self?.revert() }),
                    ("Renunță", { [weak self] in self?.dismiss() }),
                ])
                return false
            }
            // Its line ends, its mark and its alphabet are those of the file that is there.
            if let there { next = there }
        }
        next.text = text.string
        if isNew { next.encoding = .utf8 }
        if !next.fits {
            ask("Fișierul e scris într-un alfabet vechi, în care literele noi nu încap. Îl fac UTF-8? Uită-te întâi dacă diacriticele se văd bine.", [
                ("Fă-l UTF-8", { [weak self] in self?.dismiss(); self?.save(isSure: isSure, isNew: true) }),
                ("Renunță", { [weak self] in self?.dismiss() }),
            ])
            return false
        }
        do {
            try next.write(to: path)
            (file, stamp, isBehind) = (next, DiskStamp(path), false)
            isDirty = false
            isGone = false
            Unsaved.drop(path)
            keepTimer?.invalidate()
            return true
        } catch {
            keep()
            ask("Nu am putut salva: \(error.localizedDescription)", [("Am înțeles", { [weak self] in self?.dismiss() })])
            return false
        }
    }

    /// Back to what is on the disk.
    func revert() {
        Unsaved.drop(path)
        keepTimer?.invalidate()
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let there = TextFile(data) else { isDirty = false; return load() }
        (file, stamp, isBehind) = (there, DiskStamp(path), false)
        fill(there.text)
        isDirty = false
    }

    /// Nothing of it stays: it was closed without a save.
    func forget() {
        keepTimer?.invalidate()
        // Only what was shown here may go: a page that is still read, or cannot be, may have a text that waits.
        if case .text = body { Unsaved.drop(path) }
    }

    /// Claude writes in files all the time: what is open here follows, but never over what the person changed.
    func checkDisk() {
        guard !isReading else { return }
        let now = DiskStamp(path)
        guard now != stamp else { if now != nil { isBackAgain() }; return }
        guard let now else { if !isGone { isGone = true }; return }
        isBackAgain()
        guard case .text = body else { return load() }
        if isDirty { isBehind = true; return }
        isReading = true
        let path = path
        Task {
            let there = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap(TextFile.init) }.value
            isReading = false
            guard path == self.path else { return }
            guard !isDirty else { isBehind = true; return }
            stamp = now
            guard let there else { return load() }
            file = there
            if saved != FilePage.units(text?.string ?? "") { fill(there.text) }
        }
    }

    /// Only what differs from the file waits to be saved.
    private func isBackAgain() {
        guard isGone else { return }
        isGone = false
        guard case .text = body, let text else { return }
        isDirty = FilePage.units(text.string) != saved
        keep()
    }

    func moved(to new: String) {
        if isDirty { keep() }
        // Also a text that waits for a page that was never shown. The stamp stays: a new name changes nothing of it.
        if var kept = Unsaved.of(path) { Unsaved.drop(path); kept.path = new; kept.keep() }
        path = new
        needsDisplay = true
        if let text { count(FilePage.units(text.string)) }
    }

    // MARK: Questions

    /// `takesReturn`: only a question the person has just called up; others may come while they type.
    func ask(_ words: String, _ choices: [(String, () -> Void)], takesReturn: Bool = false) {
        dismiss()
        self.takesReturn = takesReturn
        let new = Banner(words, look: look, choices)
        banner = new
        addSubview(new)
        needsLayout = true
    }

    private var takesReturn = false

    func dismiss() { banner?.removeFromSuperview(); banner = nil }

    // MARK: Look and place

    /// The wheel over the numbers, the line on top or a question moves the text too. What the text itself has no use for
    /// comes back here, and must not go round in a circle.
    override func scrollWheel(with event: NSEvent) {
        guard let scroll, !isPassing else { return }
        isPassing = true
        scroll.scrollWheel(with: event)
        isPassing = false
    }
    private var isPassing = false

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil, isUnmeasured { measureSoon() } }

    override func layout() {
        super.layout()
        let top = FilePage.crumbs, tall = max(0, bounds.height - top)
        if let scroll, let gutter {
            let wide = Gutter.width(gutter.starts.count)
            gutter.frame = NSRect(x: 0, y: top, width: wide, height: tall)
            scroll.frame = NSRect(x: wide, y: top, width: max(0, bounds.width - wide), height: tall)
            if let text {
                text.minSize = NSSize(width: 0, height: scroll.contentSize.height)
                if wraps {
                    let width = scroll.contentSize.width
                    if text.frame.width != width { text.setFrameSize(NSSize(width: width, height: text.frame.height)) }
                    // Also when the old width is back.
                    settling?.invalidate()
                    settling = nil
                    if laidWidth != width, width > 0 {
                        // A long one gets its new lines once the person's hand rests: it takes too long for each step of a drag.
                        if laidWidth == 0 || (text.string as NSString).length < 200_000 { settle(width) } else {
                            let next = Timer(timeInterval: 0.12, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.settle(width) } }
                            settling = next
                            RunLoop.main.add(next, forMode: .common)
                        }
                    }
                } else if text.minSize.width != scroll.contentSize.width {
                    text.minSize.width = scroll.contentSize.width
                    // To fit it, all lines must stand: `measure` does that at its end.
                    if isMeasured { text.sizeToFit() } else if text.frame.width < scroll.contentSize.width { text.setFrameSize(NSSize(width: scroll.contentSize.width, height: text.frame.height)) }
                }
                colour()
            }
        }
        other?.frame = NSRect(x: 0, y: top, width: bounds.width, height: tall).insetBy(dx: other is NSImageView ? 16 : 0, dy: other is NSImageView ? 16 : 0)
        if let banner {
            let wide = min(bounds.width - 24, 620), high = banner.fit(wide)
            banner.frame = NSRect(x: (bounds.width - wide) / 2, y: top + 10, width: wide, height: high)
        }
    }

    override func draw(_ dirty: NSRect) {
        look.active.setFill()
        bounds.fill()
        // Where the file is, from the folder of the explorer on.
        let inside = root.flatMap { path.hasPrefix($0 + "/") ? String(path.dropFirst($0.count + 1)) : nil } ?? (path as NSString).abbreviatingWithTildeInPath
        let parts = inside.split(separator: "/").map(String.init)
        let line = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            line.append(NSAttributedString(string: part + (i + 1 < parts.count ? "  ›  " : isGone ? "  (nu mai e pe disc)" : ""),
                                           attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: i + 1 == parts.count ? look.off : look.dim]))
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingHead
        line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
        FileIcon.draw(name, in: NSRect(x: 14, y: 5, width: 16, height: 16))
        line.draw(with: NSRect(x: 36, y: 6, width: max(20, bounds.width - 50), height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if case .none(let why) = body {
            let word = NSAttributedString(string: why, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: look.off])
            word.draw(at: NSPoint(x: max(16, (bounds.width - word.size().width) / 2), y: bounds.height / 2 - 10))
        }
    }

    /// The keyboard goes to the text.
    func focusBody() {
        if case .loading = body { wantsFocus = true; return }
        wantsFocus = false
        window?.makeFirstResponder(text ?? other ?? self)
    }

    override var acceptsFirstResponder: Bool { true }

    /// The keys that a menu would have, if the bar had one. True when it was one of them.
    func key(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let letter = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if let banner, mods.isEmpty, event.keyCode == 53 { banner.chooseLast(); return true }
        if let banner, takesReturn, mods.isEmpty, [36, 76].contains(event.keyCode) { banner.choose(0); return true }
        guard mods.contains(.command) else { return false }
        func does(_ action: Selector) -> Bool { window?.firstResponder?.tryToPerform(action, with: nil) ?? false }
        func find(_ action: NSTextFinder.Action) -> Bool {
            guard let text else { return false }
            let item = NSMenuItem()
            item.tag = action.rawValue
            window?.makeFirstResponder(text)
            text.performTextFinderAction(item)
            return true
        }
        switch (letter, mods) {
        case ("s", .command): save(); return true
        case ("c", .command): return does(#selector(NSText.copy(_:)))
        case ("x", .command): return does(#selector(NSText.cut(_:)))
        case ("v", .command), ("v", [.command, .shift]): return does(#selector(NSText.paste(_:)))
        case ("a", .command): return does(#selector(NSText.selectAll(_:)))
        case ("z", .command), ("z", [.command, .shift]):
            // The field of the search has steps of its own.
            let own = (window?.firstResponder as? NSTextView)?.undoManager ?? steps
            if mods.contains(.shift) { if own.canRedo { own.redo() } } else if own.canUndo { own.undo() }
            return text != nil
        case ("f", .command): return find(.showFindInterface)
        case ("f", [.command, .option]): return find(.showReplaceInterface)
        case ("g", .command): return find(.nextMatch)
        case ("g", [.command, .shift]): return find(.previousMatch)
        case ("e", .command): return find(.setSearchString)
        default: return false
        }
    }
}
