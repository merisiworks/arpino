import AppKit
@preconcurrency import ApplicationServices
import ArpinoCore
import Carbon.HIToolbox

/// Asks the running apps through the Accessibility API of macOS. Nothing in another app is pressed, selected or typed.
/// The only thing that this writes there is the request of `requestPages`.
struct LiveAccessibilityReads: AccessibilityReading {
    // MARK: Without a message

    func application(_ process: pid_t) -> AXUIElement { AXUIElementCreateApplication(process) }

    func process(of element: AXUIElement) -> pid_t? {
        var process: pid_t = 0
        guard AXUIElementGetPid(element, &process) == .success, process > 0 else { return nil }
        return process
    }

    func setTimeout(_ seconds: Float, for element: AXUIElement) { AXUIElementSetMessagingTimeout(element, seconds) }

    func secureInputIsActive() -> Bool { IsSecureEventInputEnabled() }

    // MARK: The screen

    func windowOnMenuLevel() -> WindowOnTop? { .onMenuLevel() }
    func windowsOnScreen() -> [WindowOnTop] { WindowOnTop.all() }

    func focusedApplication(waiting seconds: Float) -> AXUIElement? {
        let named = Self.askingScreen(until: .now() + Double(seconds)) { screen in
            // macOS also names an app that does not answer, with the value beside the error. An Electron app is like
            // that until somebody has asked for its pages.
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(screen, kAXFocusedApplicationAttribute as CFString, &value)
            return Self.element(value)
        }
        return named ?? NSWorkspace.shared.frontmostApplication.map { application($0.processIdentifier) }
    }

    func hit(at point: DesktopPoint, isOwn: Bool, waiting seconds: Float) -> Hit? {
        let end = DispatchTime.now() + Double(seconds)
        func ask(_ screen: AXUIElement) -> Hit? {
            var element: AXUIElement?
            return switch AXUIElementCopyElementAtPosition(screen, Float(point.x), Float(point.y), &element) {
            case .success: element.map(Hit.element)
            case .noValue: .nothing
            default: nil
            }
        }
        if isOwn {
            // Another app can cover the window of Arpino there, and the main thread must not wait for that one.
            let answer = Self.onMainThread { () -> (isOwn: Bool, hit: Hit?)? in
                MainActor.assumeIsolated { WindowOnTop.at(point) }.map { top in
                    top.process == getpid() ? (true, ask(Self.screen)) : (false, nil)
                }
            }
            guard let answer else { return nil }
            if answer.isOwn { return answer.hit }
        }
        return Self.askingScreen(until: end, ask)
    }

    private static let screen = AXUIElementCreateSystemWide()
    /// The time limit for the screen is also the one of every other element that has none of its own. So only one
    /// thread at a time asks other apps through it. A question about a window of Arpino leaves the limit as it is.
    private static let screenTurn = DispatchSemaphore(value: 1)

    /// Nil also if the time was over before it was the turn of this question.
    static func askingScreen<Answer>(until end: DispatchTime, _ question: (AXUIElement) -> Answer?) -> Answer? {
        guard screenTurn.wait(timeout: end) == .success else { return nil }
        defer { screenTurn.signal() }
        let now = DispatchTime.now()
        // A limit of zero would mean the usual one of macOS, and that is long.
        guard now < end else { return nil }
        AXUIElementSetMessagingTimeout(
            screen, Float(end.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000)
        return question(screen)
    }

    // MARK: The window

    func focus(in application: AXUIElement) -> (window: AXUIElement?, element: AXUIElement?)? {
        // Nobody needs the role of the app. But Chromium describes its pages only after somebody has asked for it.
        values([kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute, kAXRoleAttribute], of: application).map {
            (Self.element($0[0]), Self.element($0[1]))
        }
    }

    func window(_ element: AXUIElement) -> FrontWindow? {
        guard let process = process(of: element),
              let values = values(
                  [kAXMinimizedAttribute, kAXPositionAttribute, kAXSizeAttribute, "AXFullScreen"], of: element),
              Self.boolean(values[0]) != true, let frame = Self.frame(values[1], values[2]) else { return nil }
        return FrontWindow(
            element: element, process: process, frame: frame, isInFullScreen: Self.boolean(values[3]) == true)
    }

    func titleBarButtons(of window: AXUIElement) -> [AXUIElement]? {
        values([kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute,
                kAXFullScreenButtonAttribute], of: window)?.compactMap(Self.element)
    }

    // MARK: The elements in it

    func facts(of element: AXUIElement) -> ElementFacts? {
        // Chromium gives each of its elements a number, and no other app knows this attribute.
        guard let values = values(
            [kAXRoleAttribute, kAXSubroleAttribute, kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute,
             kAXParentAttribute, "ChromeAXNodeId"], of: element), let role = Self.string(values[0]) else { return nil }
        return ElementFacts(
            role: role, subrole: Self.string(values[1]), isEnabled: Self.boolean(values[2]),
            frame: Self.frame(values[3], values[4]), parent: Self.element(values[5]), isFromChromium: values[6] != nil,
            isPlaceKnown: Self.place(values[3], values[4]) != nil)
    }

    func children(of element: AXUIElement) -> [AXUIElement]? {
        asking(element) {
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
            // Only this error says that the app gave no answer. All others are answers: there is nothing in the
            // element.
            return error == .cannotComplete ? nil : Self.elements(value) ?? []
        }
    }

    func isWebView(_ group: AXUIElement) -> Bool? {
        asking(group) {
            var names: CFArray?
            let error = AXUIElementCopyParameterizedAttributeNames(group, &names)
            // Only this view of macOS has it.
            return error == .cannotComplete ? nil : (names as? [String])?.contains("AXConvertRelativeFrame") == true
        }
    }

    func visibleRows(of table: AXUIElement) -> [AXUIElement]? {
        guard let values = values([kAXVisibleRowsAttribute, kAXHeaderAttribute], of: table),
              let rows = Self.elements(values[0]) else { return nil }
        return rows + [Self.element(values[1])].compactMap { $0 }
    }

    func visibleElements(of page: AXUIElement) -> [AXUIElement]? {
        asking(page) {
            var value: CFTypeRef?
            let error = AXUIElementCopyParameterizedAttributeValue(
                page, "AXUIElementsForSearchPredicate" as CFString, Self.visibleSearch as CFDictionary, &value)
            return error == .success ? Self.searchResults(value) : nil
        }
    }

    /// As many results as this say that there can be others.
    static let visibleElementLimit = 5_000

    /// The search that browsers offer to screen readers. They have a key for controls too, but each browser leaves out
    /// others: Safari the tabs, Firefox the menu items, and Chrome the options of a list. WebKit takes a missing limit
    /// as zero, and Firefox needs the direction.
    static var visibleSearch: [String: Any] {
        ["AXDirection": "AXDirectionNext", "AXResultsLimit": visibleElementLimit, "AXVisibleOnly": true,
         "AXSearchKey": ["AXAnyTypeSearchKey"]]
    }

    func styles(of element: AXUIElement) -> [String]? {
        values(["AXDOMClassList"], of: element).map { $0[0] as? [String] ?? [] }
    }

    func searchButton(of field: AXUIElement) -> AXUIElement? {
        values([kAXSearchButtonAttribute], of: field).flatMap { Self.element($0[0]) }
    }

    func actions(of element: AXUIElement) -> [String]? {
        asking(element) {
            var names: CFArray?
            return AXUIElementCopyActionNames(element, &names) == .cannotComplete ? nil : names as? [String] ?? []
        }
    }

    func canSet(_ attribute: String, of element: AXUIElement) -> Bool? {
        asking(element) {
            var canSet = DarwinBoolean(false)
            let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &canSet)
            return error == .cannotComplete ? nil : error == .success && canSet.boolValue
        }
    }

    func isExpanded(_ button: AXUIElement) -> Bool? {
        values([kAXExpandedAttribute], of: button).map { Self.boolean($0[0]) ?? false }
    }

    func position(of slider: AXUIElement) -> Double? {
        let attributes = [kAXRoleAttribute, kAXValueAttribute, kAXMinValueAttribute, kAXMaxValueAttribute]
        guard !secureInputIsActive(), let values = values(attributes, of: slider), !secureInputIsActive()
        else { return nil }
        return Self.position(role: values[0], value: values[1], from: values[2], to: values[3])
    }

    func letterCount(of text: AXUIElement) -> Int? {
        values([kAXRoleAttribute, kAXVisibleCharacterRangeAttribute], of: text)
            .flatMap { Self.letterCount(role: $0[0], visible: $0[1]) }
    }

    func letter(_ number: Int, of text: AXUIElement) -> DesktopRect? {
        asking(text) {
            var letter = CFRange(location: number, length: 1), place: CFTypeRef?
            guard let range = AXValueCreate(.cfRange, &letter),
                  AXUIElementCopyParameterizedAttributeValue(
                    text, kAXBoundsForRangeParameterizedAttribute as CFString, range, &place) == .success
            else { return nil }
            return Self.letter(at: place)
        }
    }

    func name(of element: AXUIElement, role: String) -> ControlName? {
        ControlName.read(
            secureInputIsActive: secureInputIsActive,
            copy: { values([kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute], of: element) },
            strings: { Self.names(role: $0[0], title: $0[1], description: $0[2], of: role) })
    }

    private func asking<Answer>(_ element: AXUIElement, _ question: @escaping () -> Answer?) -> Answer? {
        process(of: element) == getpid() ? Self.onMainThread(question) : question()
    }

    /// For a window of Arpino itself, AppKit answers on the thread that asks. But it works only on the main thread.
    private static func onMainThread<Answer>(_ question: @escaping () -> Answer?) -> Answer? {
        MainThread.ask(within: 250_000_000, question)
    }

    // MARK: The answers

    /// The values of these attributes, in one message. Nil for an attribute that the element does not have.
    private func values(_ names: [String], of element: AXUIElement) -> [CFTypeRef?]? {
        asking(element) {
            var values: CFArray?
            // Without an option, one missing value does not end the message.
            guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success,
                  let values = values as [AnyObject]?, values.count == names.count else { return nil }
            return values.map { Self.isMissing($0) ? nil : $0 }
        }
    }

    /// In the place of a missing value, the answer has a null or an error.
    static func isMissing(_ value: CFTypeRef) -> Bool {
        if CFGetTypeID(value) == CFNullGetTypeID() { return true }
        return CFGetTypeID(value) == AXValueGetTypeID()
            && AXValueGetType(unsafeDowncast(value, to: AXValue.self)) == .axError
    }

    // An app can answer with a value of any type. Nil means that it is not the right one.

    static func string(_ value: CFTypeRef?) -> String? {
        guard let value, CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFString.self) as String
    }

    static func boolean(_ value: CFTypeRef?) -> Bool? {
        guard let value, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self))
    }

    static func position(
        role: CFTypeRef?, value: CFTypeRef?, from least: CFTypeRef?, to most: CFTypeRef?
    ) -> Double? {
        guard string(role) == kAXSliderRole,
              let value = number(value), let least = number(least), let most = number(most) else { return nil }
        let position = (value - least) / (most - least)
        return (0...1).contains(position) ? position : nil
    }

    /// None if the element has another role by now.
    static func names(
        role: CFTypeRef?, title: CFTypeRef?, description: CFTypeRef?, of expectedRole: String
    ) -> [String] {
        string(role) == expectedRole ? [title, description].compactMap(string) : []
    }

    private static func number(_ value: CFTypeRef?) -> Double? {
        guard let value, CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }
        return (unsafeDowncast(value, to: CFNumber.self) as NSNumber).doubleValue
    }

    static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func elements(_ value: CFTypeRef?) -> [AXUIElement]? {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }
        return (unsafeDowncast(value, to: CFArray.self) as [AnyObject]).compactMap { element($0) }
    }

    /// The results of a search in a page. While VoiceOver runs, macOS puts each of them into a dictionary, in every
    /// browser. Nil if a result is neither an element nor such a dictionary: something would be missing then, and
    /// nobody would know.
    static func searchResults(_ value: CFTypeRef?) -> [AXUIElement]? {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }
        var results: [AXUIElement] = []
        for entry in unsafeDowncast(value, to: CFArray.self) as [AnyObject] {
            let wrapped = (entry as? NSDictionary)?["AXSearchResultElement"] as AnyObject?
            guard let result = element(entry) ?? element(wrapped) else { return nil }
            results.append(result)
        }
        return results
    }

    /// Nil also if the element has no size.
    static func frame(_ position: CFTypeRef?, _ size: CFTypeRef?) -> DesktopRect? {
        place(position, size).flatMap { $0.isFiniteAndPositive ? $0 : nil }
    }

    /// Where the element is, also if it has no size. The Accessibility API and `DesktopRect` use the same coordinates,
    /// with the origin in the top left corner of the main display.
    static func place(_ position: CFTypeRef?, _ size: CFTypeRef?) -> DesktopRect? {
        var origin = CGPoint.zero, extent = CGSize.zero
        guard copy(position, .cgPoint, to: &origin), copy(size, .cgSize, to: &extent),
              [origin.x, origin.y, extent.width, extent.height].allSatisfy(\.isFinite) else { return nil }
        return DesktopRect(x: origin.x, y: origin.y, width: extent.width, height: extent.height)
    }

    /// Nil if the text does not show its beginning.
    static func letterCount(role: CFTypeRef?, visible: CFTypeRef?) -> Int? {
        var letters = CFRange()
        guard string(role) == kAXStaticTextRole, copy(visible, .cfRange, to: &letters),
              letters.location == 0, letters.length > 0 else { return nil }
        return letters.length
    }

    /// The end of an empty line has no width, but it tells where the line is.
    static func letter(at bounds: CFTypeRef?) -> DesktopRect? {
        var place = CGRect.zero
        guard copy(bounds, .cgRect, to: &place) else { return nil }
        let letter = DesktopRect(
            x: place.origin.x, y: place.origin.y, width: max(1, place.width), height: place.height)
        return letter.isFiniteAndPositive ? letter : nil
    }

    private static func copy(_ value: CFTypeRef?, _ type: AXValueType, to result: UnsafeMutableRawPointer) -> Bool {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), type, result)
    }
}
