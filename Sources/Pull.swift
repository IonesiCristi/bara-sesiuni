import AppKit

/// What the person does to the window by the bar itself, as with any title bar: an empty place moves it, its top edge resizes it.
enum Pull {
    case move, top

    static let edge: CGFloat = 4
    static let least: CGFloat = 360

    /// Nil where a tab or a button takes the click. `isUnderMenu`: the window touches the menu bar, and the mouse is
    /// often thrown up there to hit a tab.
    static func at(_ p: CGPoint, isUnderMenu: Bool, isFree: Bool) -> Pull? {
        if p.y < edge, !isUnderMenu { return .top }
        return isFree ? .move : nil
    }

    /// The window after the mouse went `by` that far. `ceiling` is the highest its top may stand: below the menu bar.
    func frame(from start: CGRect, by d: CGSize, ceiling: CGFloat) -> CGRect {
        switch self {
        case .move: return CGRect(x: (start.minX + d.width).rounded(), y: max(ceiling, start.minY + d.height).rounded(), width: start.width, height: start.height)
        case .top:
            let y = min(max(ceiling, start.minY + d.height), max(start.minY, start.maxY - Pull.least)).rounded()
            return CGRect(x: start.minX, y: y, width: start.width, height: start.maxY - y)
        }
    }
}

/// The Claude window as macOS lets the bar move it. Needs the same permission as the menu.
struct WindowHandle {
    let element: AXUIElement

    /// `frame` is where the window list sees it: that tells it from the app's other windows.
    init?(frame: CGRect, in app: NSRunningApplication) {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        let windows: [AXUIElement] = ClaudeMenu.value(root, kAXWindowsAttribute) ?? []
        guard let one = windows.first(where: {
            guard let at = WindowHandle($0).frame else { return false }
            return abs(at.minX - frame.minX) < 2 && abs(at.minY - frame.minY) < 2 && abs(at.width - frame.width) < 2 && abs(at.height - frame.height) < 2
        }) else { return nil }
        self.init(one)
        // A slow answer must not hold the mouse.
        AXUIElementSetMessagingTimeout(one, 0.3)
    }

    init(_ element: AXUIElement) { self.element = element }

    var isFullScreen: Bool { ClaudeMenu.value(element, "AXFullScreen") ?? false }

    /// Nil when the app did not answer in time: a window of no size at the corner of the screen is no answer.
    var frame: CGRect? {
        var (at, size) = (CGPoint.zero, CGSize.zero)
        guard let a: AXValue = ClaudeMenu.value(element, kAXPositionAttribute), AXValueGetValue(a, .cgPoint, &at),
              let b: AXValue = ClaudeMenu.value(element, kAXSizeAttribute), AXValueGetValue(b, .cgSize, &size), size.width > 1, size.height > 1 else { return nil }
        return CGRect(origin: at, size: size)
    }

    @discardableResult func place(at point: CGPoint) -> Bool {
        var at = point
        guard let value = AXValueCreate(.cgPoint, &at) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }

    @discardableResult func resize(to new: CGSize) -> Bool {
        var size = new
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
    }

    /// The app has a least size of its own: the bottom must not move because of it when the top is pulled.
    /// Returns where the window really is, or nil when nobody can tell.
    @discardableResult func set(_ goal: CGRect, pull: Pull = .move) -> CGRect? {
        guard let now = frame else { return nil }
        var size = goal.size
        if goal.size != now.size {
            // Grows into free room only: a window that would reach past the screen is cut short by macOS.
            if goal.minX < now.minX || goal.minY < now.minY { place(at: goal.origin) }
            // No answer in time: it will do it all the same, and another question would only hold the mouse longer.
            if resize(to: goal.size) { size = frame?.size ?? goal.size } else {
                place(at: goal.origin)
                return goal
            }
        }
        place(at: CGPoint(x: goal.minX, y: pull == .top ? goal.maxY - size.height : goal.minY))
        return frame ?? CGRect(origin: goal.origin, size: size)
    }

    func minimize() { AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
}

/// Where a double click on the bar takes the window: over the whole screen, or back.
func filled(_ now: CGRect, screen: CGRect, before: CGRect?) -> CGRect {
    let isFull = abs(now.minX - screen.minX) < 12 && abs(now.width - screen.width) < 24 && now.minY < screen.minY + 12 && now.maxY > screen.maxY - 24
    guard isFull else { return screen }
    if let before, screen.intersection(before).width > 200, before.minY >= screen.minY - 1, before.minY < screen.maxY - 100, before.size != screen.size { return before }
    return screen.insetBy(dx: (screen.width * 0.12).rounded(), dy: (screen.height * 0.08).rounded())
}

/// Let go over another screen than the one that holds most of it, a window goes to where the mouse is, as macOS does it:
/// else its title row could end on a screen that does not show it.
func landed(_ window: CGRect, mouse: CGPoint, screens: [CGRect], whole: [CGRect]? = nil) -> CGRect {
    // `screens` are the free parts; macOS counts the menu bar of a screen too.
    let whole = whole ?? screens
    func share(_ one: CGRect, _ window: CGRect) -> CGFloat { let part = one.intersection(window); return part.isNull ? 0 : part.width * part.height }
    func most(_ window: CGRect) -> Int? { whole.indices.max { share(whole[$0], window) < share(whole[$1], window) } }
    guard let i = whole.firstIndex(where: { $0.contains(mouse) }), most(window) != i else { return window }
    let here = screens[i]
    // Only as far as it must: its middle comes on that screen, and its top not above it.
    let x = min(max(window.midX, here.minX + 1), here.maxX - 1) - window.width / 2, y = min(max(window.midY, here.minY + 1), here.maxY - 1) - window.height / 2
    var end = CGRect(x: x.rounded(), y: max(here.minY, y).rounded(), width: window.width, height: window.height)
    // It reaches past a side as well, and another screen still holds more: all of it comes over.
    if most(end) != i { end.origin = CGPoint(x: min(max(end.minX, here.minX), max(here.minX, here.maxX - end.width)), y: min(end.minY, max(here.minY, here.maxY - end.height))) }
    return end
}
