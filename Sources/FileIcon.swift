import AppKit

/// The little marks in front of file names, as in an editor.
@MainActor enum FileIcon {
    private enum Mark { case text(String, Int, CGFloat), symbol(String, Int) }

    private static let kinds: [String: Mark] = {
        var all: [String: Mark] = [:]
        func add(_ list: String, _ mark: Mark) { for one in list.split(separator: " ") { all[String(one)] = mark } }
        add("md markdown mdx", .text("M↓", 0x519aba, 9))
        add("js mjs cjs jsx", .text("JS", 0xe8a33d, 9))
        add("ts tsx mts cts", .text("TS", 0x519aba, 9))
        add("json jsonl json5 jsonc webmanifest", .text("{}", 0xe8a33d, 10.5))
        add("html htm xml vue svelte astro plist", .text("<>", 0xe37933, 10))
        add("css scss sass less", .text("#", 0x519aba, 12))
        add("py ipynb", .text("Py", 0x4b8bbe, 9.5))
        add("rb php go rs java kt c h cpp hpp cs m mm lua r dart", .symbol("chevron.left.forwardslash.chevron.right", 0x519aba))
        add("swift", .symbol("swift", 0xe37933))
        add("sh zsh bash command fish", .symbol("terminal", 0x8dc149))
        add("sql sqlite db", .symbol("cylinder.split.1x2", 0xf55385))
        add("yml yaml toml ini conf cfg env", .symbol("gearshape", 0x6d8086))
        add("png jpg jpeg gif webp heic svg ico bmp tiff tif avif icns psd ai", .symbol("photo", 0xa074c4))
        add("mp4 mov m4v webm mkv avi", .symbol("film", 0xf55385))
        add("mp3 wav m4a aac flac aiff ogg", .symbol("waveform", 0xf55385))
        add("pdf", .symbol("doc.richtext", 0xcc3e44))
        add("doc docx rtf pages odt", .symbol("doc.text", 0x519aba))
        add("xls xlsx csv tsv numbers", .symbol("tablecells", 0x8dc149))
        add("ppt pptx key", .symbol("rectangle.on.rectangle", 0xe37933))
        add("zip tar gz tgz rar 7z dmg", .symbol("archivebox", 0x6d8086))
        add("ttf otf woff woff2", .symbol("textformat", 0xcc3e44))
        add("lock", .symbol("lock", 0x6d8086))
        return all
    }()

    private static func mark(_ name: String, isFolder: Bool) -> Mark {
        if isFolder { return .symbol("folder", 0x7a8ba3) }
        let low = name.lowercased()
        if low.hasPrefix(".git") { return .symbol("arrow.triangle.branch", 0xe06c5c) }
        if low == ".env" || low.hasPrefix(".env.") { return .symbol("gearshape", 0x6d8086) }
        if low == "dockerfile" { return .symbol("shippingbox", 0x519aba) }
        return kinds[(low as NSString).pathExtension] ?? .symbol("doc", 0x7a8ba3)
    }

    private static var images: [String: NSImage] = [:]

    static func draw(_ name: String, isFolder: Bool = false, in box: NSRect, fraction: CGFloat = 1) {
        switch mark(name, isFolder: isFolder) {
        case .text(let text, let color, let size):
            let word = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.hex(color).withAlphaComponent(fraction)])
            let at = word.size()
            word.draw(at: NSPoint(x: box.midX - at.width / 2, y: box.midY - at.height / 2))
        case .symbol(let symbol, let color):
            let key = "\(symbol) \(color)"
            if images[key] == nil {
                let how = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular).applying(.init(paletteColors: [.hex(color)]))
                images[key] = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(how) ?? NSImage()
            }
            guard let image = images[key], image.size.width > 0 else { return }
            let scale = min(1, box.width / image.size.width, box.height / image.size.height), size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
        }
    }
}
