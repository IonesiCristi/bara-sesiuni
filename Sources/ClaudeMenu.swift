import AppKit

/// Presses the Claude app's own commands: those of View → Split View, and two more. macOS lets the bar do that only once the person allows it
/// in System Settings → Privacy & Security → Accessibility.
enum ClaudeMenu: String, CaseIterable {
    case newRight = "New Session on the Right"
    case close = "Close Split View"
    case focusNext = "Focus Next Split View"
    case moveLeft = "Move Split View Left"
    case moveRight = "Move Split View Right"
    /// In the half with the cursor, which shows it in place of its session.
    case newHere = "New Session"
    /// What that half showed before. Greyed out when it showed nothing.
    case back = "Back"
    case showSidebar = "Show Sidebar"
    case hideSidebar = "Hide Sidebar"

    private var path: [String] {
        switch self {
        case .newHere: ["File", rawValue]
        case .back: ["Go", rawValue]
        case .showSidebar, .hideSidebar: ["View", rawValue]
        default: ["View", "Split View", rawValue]
        }
    }

    /// All that the bar looks for in the menus.
    static let words = Set(allCases.flatMap(\.path))

    static var isAllowed: Bool { AXIsProcessTrusted() }

    @MainActor private static var hasAsked = false

    /// Shows the system's own question. Only a click of the person leads here.
    /// macOS gives its permission to one build of the bar. After an update the old entry still looks switched on in the
    /// settings, but it counts for nothing, and switching it off and on does not help. So it is taken away first; the
    /// person then switches on the new one.
    @MainActor static func askPerson() async {
        guard !isAllowed else { return }
        let isFirst = !hasAsked
        hasAsked = true
        // Once in a run: a later one would take away the entry the question has just made, and an open question makes no other.
        if isFirst { await forgetOldBuild() }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        // The question's own button opens the list, and closes the question. A later click opens the list by itself too.
        if !isFirst, let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(page) }
    }

    /// Only the bar's own entry, and only from the installed app: a test has no such name.
    private static func forgetOldBuild() async {
        guard let id = Bundle.main.bundleIdentifier, id == "local.bara-sesiuni" else { return }
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        run.arguments = ["reset", "Accessibility", id]
        (run.standardOutput, run.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            run.terminationHandler = { _ in done.resume() }
            do { try run.run() } catch { run.terminationHandler = nil; done.resume() }
        }
    }

    /// False when the command is not there or is greyed out.
    func press(in app: NSRunningApplication) -> Bool {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        guard let bar: AXUIElement = ClaudeMenu.value(root, kAXMenuBarAttribute) else { return false }
        var at = bar
        let isEnglish = ClaudeMenu.items(of: bar).contains { ClaudeMenu.value($0, kAXTitleAttribute) == "View" }
        for title in path {
            let titles = isEnglish ? [title] : MenuWords.of(title, in: app.bundleURL).union([title])
            guard let next = ClaudeMenu.items(of: at).first(where: { titles.contains(ClaudeMenu.value($0, kAXTitleAttribute) ?? "") }) else { return false }
            at = next
        }
        guard ClaudeMenu.value(at, kAXEnabledAttribute) ?? false else { return false }
        return AXUIElementPerformAction(at, kAXPressAction as CFString) == .success
    }

    static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success else { return nil }
        return found as? T
    }

    /// A menu title holds one menu, and the menu holds the items.
    private static func items(of element: AXUIElement) -> [AXUIElement] {
        let children: [AXUIElement] = value(element, kAXChildrenAttribute) ?? []
        return children.flatMap { child -> [AXUIElement] in
            let role: String? = value(child, kAXRoleAttribute)
            return role == kAXMenuRole ? value(child, kAXChildrenAttribute) ?? [] : [child]
        }
    }
}
