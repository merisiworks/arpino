import ApplicationServices
import ArpinoCore

/// The window that gets the keys and the clicks of the person. It can also be an open menu, a popover, or a sheet: a
/// question or a panel that hangs at a window.
struct FrontWindow: Equatable, @unchecked Sendable {
    let element: AXUIElement
    let process: pid_t
    /// What its app tells.
    let ownFrame: DesktopRect
    /// The same with the bar that Chrome shows above it in full screen.
    fileprivate(set) var frame: DesktopRect
    let isInFullScreen: Bool

    init(element: AXUIElement, process: pid_t, frame: DesktopRect, isInFullScreen: Bool = false) {
        self.element = element
        self.process = process
        self.ownFrame = frame
        self.frame = frame
        self.isInFullScreen = isInFullScreen
    }

    /// Whether macOS can mean this window. For a menu, an alert or a sheet it can have a larger one, with the same
    /// margin on each side. And macOS and the apps round their numbers in different ways.
    ///
    /// Until a window has reached its place, macOS has it elsewhere, for example while a popover still grows.
    func canBe(_ other: WindowOnTop) -> Bool {
        let a = ownFrame, b = other.frame
        let margins = [a.x - b.x, a.y - b.y, b.maxX - a.maxX, b.maxY - a.maxY]
        guard process == other.process, let least = margins.min(), let most = margins.max() else { return false }
        return least >= -1 && most - least <= 2
    }
}

extension ElementFacts {
    /// Whether this is a window, or lies in a window of its own although its app names something around it: a sheet
    /// hangs at a window, and a popover at the button that opens it.
    var isWindow: Bool { [kAXWindowRole, kAXSheetRole, kAXPopoverRole].contains(role) }
}

extension AppQuestions {
    /// The window in front, in whatever app. It does not have to be the app that macOS calls active: Spotlight and
    /// Control Center get the keys while another app stays active behind them.
    ///
    /// Without these answers nothing else can be asked, so they can take all the time that is left.
    func frontWindow() -> FrontWindow? {
        if let menu = openMenu() { return menu }
        guard let app = focusedApplication(), let focus = ask(app, waiting: .max, reads.focus),
              let window = focus.element.flatMap(popover) ?? focus.window else { return nil }
        return ask(window, waiting: .max, reads.window).map(withBar)
    }

    /// In full screen, Chrome shows its tabs and its address field above the window. They still belong to it.
    private func withBar(above window: FrontWindow) -> FrontWindow {
        guard window.isInFullScreen, let parts = ask(window.element, waiting: .max, reads.children)
        else { return window }
        let frame = window.frame
        let bar = parts.lazy.compactMap { ask($0, waiting: .max, reads.facts)?.frame }.first {
            $0.x == frame.x && $0.width == frame.width && $0.y < frame.y && $0.maxY >= frame.y
        }
        guard let bar else { return window }
        var window = window
        window.frame = DesktopRect(x: frame.x, y: bar.y, width: frame.width, height: frame.maxY - bar.y)
        return window
    }

    /// Whether a text field has the keyboard, so that keys write there.
    func textHasFocus() -> Bool {
        guard let app = focusedApplication(), let element = ask(app, waiting: .max, reads.focus)?.element,
              let facts = ask(element, reads.facts) else { return false }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(facts.role)
    }

    /// While a menu is open, its app names no window, or the one behind the menu. So macOS must say where the menu is.
    private func openMenu() -> FrontWindow? {
        guard isRunning, let window = reads.windowOnMenuLevel(),
              let item = element(at: window.frame.center, isOwn: window.process == getpid()),
              let menu = wayUp(from: item).first(where: { $0.facts.role == kAXMenuRole }) else { return nil }
        // Chrome draws its menu itself, and some items lie beside the menu in the same window.
        let around = menu.facts.isFromChromium
            ? wayUp(from: menu.element, menu.facts).first { $0.facts.role == kAXWindowRole } : nil
        return ask((around ?? menu).element, waiting: .max, reads.window)
    }

    /// Whether the app says that a click at this point goes into the window, or into something that hangs at it.
    ///
    /// An app can show a part of a window in another one: its toolbar in full screen, or the list under the address
    /// field of Safari. macOS knows only that other one.
    func isIn(_ window: FrontWindow, at point: DesktopPoint) -> Bool {
        element(at: point, isOwn: window.process == getpid()).map { isIn(window, $0) } == true
    }

    /// Whether this element belongs to the window.
    func isIn(_ window: FrontWindow, _ element: AXUIElement, _ facts: ElementFacts? = nil) -> Bool {
        wayUp(from: element, facts).contains { $0.element == window.element }
    }

    /// The popovers of the same app that lie over the window without having the keyboard. A popover with nothing but
    /// buttons is like that. Not every app names such a popover as a part of its window, so macOS must say where it is.
    ///
    /// - Parameter area: Only the controls there count.
    /// - Returns: Also whether all of these controls lie in the window, because no others are offered. If nobody can
    ///   tell what one of the windows above this one is, it can be a popover too.
    func popovers(over window: FrontWindow, in area: DesktopRect) -> (found: [AXUIElement], isComplete: Bool) {
        let windows = reads.windowsOnScreen()
        var found: [AXUIElement] = [], isComplete = true
        // Several can be the front window, for example a border that the app draws around it. So this goes on to the
        // last one. If macOS has none in its place, all windows follow.
        let last = windows.lastIndex(where: window.canBe) ?? windows.endIndex
        for (number, other) in windows[..<last].enumerated()
        where other.process == window.process && !window.canBe(other) && other.frame.intersection(area) != nil {
            // One can reach out of the window, or lie completely beside it.
            let part = other.frame.intersection(window.frame), middle = (part ?? other.frame).center
            guard let top = element(at: middle).flatMap(windowOrApp) else {
                isComplete = false
                continue
            }
            let owner = reads.process(of: top.element)
            if owner == window.process {
                if top.facts.role == kAXPopoverRole {
                    if part != nil { found.append(top.element) }
                    let inArea = (top.facts.frame ?? other.frame).intersection(area)
                    if inArea?.intersection(window.frame) != inArea { isComplete = false }
                }
                // The front window itself gets the clicks there, or a part of the app that is no window.
                if top.element == window.element || !top.facts.isWindow { continue }
                let topWindow = top.facts.frame.map {
                    FrontWindow(element: top.element, process: window.process, frame: $0)
                }
                if topWindow?.canBe(other) == true { continue }
            }
            // Clicks can go through a window, for example through a border that the app draws around its own. But if a
            // higher one gets them, nobody knows what this one is.
            if windows[..<number].contains(where: { $0.process == owner && $0.frame.contains(middle) }) {
                isComplete = false
            }
        }
        return (found, isComplete)
    }

    /// Whether the element belongs to the app of the window. In a panel for files, some parts belong to a service of
    /// macOS, but the window around them does not.
    func isInApp(of window: FrontWindow, _ element: AXUIElement) -> Bool {
        reads.process(of: element) == window.process
            || wayUp(from: element).contains { reads.process(of: $0.element) == window.process }
    }

    /// The popover around the element. While a popover is open, its app names the window behind it as focused.
    private func popover(around element: AXUIElement) -> AXUIElement? {
        windowOrApp(around: element).flatMap { $0.facts.role == kAXPopoverRole ? $0.element : nil }
    }

    /// The window around the element, or its app if there is none. In Chromium the way up can be long, and it has no
    /// popovers of this kind. So there, this is the element itself.
    private func windowOrApp(around element: AXUIElement) -> Place? {
        wayUp(from: element).first {
            $0.facts.isWindow || $0.facts.role == kAXApplicationRole || $0.facts.isFromChromium
        }
    }
}
