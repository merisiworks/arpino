import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import ServiceManagement
import SwiftUI
import Testing

/// What macOS decides, in a test.
@MainActor
final class FakeMacOS {
    /// macOS says this for an app that was never a login item.
    var loginItem = SMAppService.Status.notFound
    var refusesLoginItem = false
    var allowsScreenRecording = false
    private(set) var screenRecordingRequests = 0
    /// What the Finder has shown.
    private(set) var shownInFinder: [String] = []

    var choices: MacOSChoices {
        MacOSChoices(
            loginItem: { self.loginItem },
            openAtLogin: { isOn in
                if self.refusesLoginItem { throw CocoaError(.featureUnsupported) }
                self.loginItem = isOn ? .enabled : .notRegistered
            },
            allowsScreenRecording: { self.allowsScreenRecording },
            requestScreenRecording: { self.screenRecordingRequests += 1 },
            showInFinder: { self.shownInFinder.append($0.path) })
    }

    /// The person comes back from System Settings.
    func comeBack() {
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    }
}

/// A person at the Settings window, with a real settings file. The window is not on the screen.
@MainActor
final class SettingsPerson {
    let folder: SettingsFolder
    let store: SettingsStore
    let macOS = FakeMacOS()
    private(set) var editor: SettingsEditor!
    private(set) var controller: SettingsWindowController!
    private(set) var window: SettingsWindow!

    /// What the app was told: true when a recorder begins to listen, false when it ends.
    private(set) var recordings: [Bool] = []
    /// What VoiceOver says by itself.
    private(set) var announcements: [String] = []

    private let assistiveApp: EnhancedUserInterfaceScope
    private let menus = MenuUser()

    /// The window shows this pane, and Arpino has read the file. Without a text, there is none.
    init(_ text: String? = nil, showing pane: SettingsPane = .general) async throws {
        assistiveApp = try EnhancedUserInterfaceScope.begin()
        folder = try SettingsFolder()
        if let text { try folder.write(text) }
        store = SettingsStore(file: folder.file)
        editor = SettingsEditor(store: store, macOS: macOS.choices) { [weak self] in self?.recordings.append($0) }
        editor.announce = { [weak self] in self?.announcements.append($0) }
        editor.locale = Locale(identifier: "en_US")
        editor.look = .standard
        editor.pane = pane
        controller = SettingsWindowController(editor: editor)
        openWindow()
        await reload()
    }

    isolated deinit {
        window.close()
        assistiveApp.end()
    }

    var settings: ArpinoSettings { store.settings }

    // MARK: What the window shows

    /// Lets SwiftUI show the latest change.
    func layOut() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Waits until every change is in the file. Gives what a Quit would say.
    @discardableResult
    func waitForTheFile() async -> SettingsFileProblem? {
        let refusal = await withCheckedContinuation { written in store.finishWriting { written.resume(returning: $0) } }
        layOut()
        return refusal
    }

    /// Arpino reads the file again.
    func reload() async {
        await withCheckedContinuation { read in store.reload { read.resume() } }
        layOut()
    }

    /// The first view of this class in the window.
    func view<Found: NSView>(_ kind: Found.Type) -> Found? {
        func search(_ view: NSView) -> Found? { view as? Found ?? view.subviews.lazy.compactMap(search).first }
        return window.contentView.flatMap(search)
    }

    /// Everything that VoiceOver finds in the window.
    var elements: [HostedAccessibilityElement] {
        layOut()
        return window.contentView.map { HostedAccessibilityElement(object: $0).subtree() } ?? []
    }

    /// The control with this place of the settings file, or with this name.
    func control(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws
        -> HostedAccessibilityElement {
        let found = elements.filter { $0.identifier == name || $0.label == name }
        return try #require(found.count == 1 ? found.first : nil, "\(found.count) controls are \(name)",
                            sourceLocation: sourceLocation)
    }

    private func field(_ place: String) throws -> NSTextField {
        // VoiceOver finds the cell of a text field, and not its view.
        try #require((control(place).object as? NSCell)?.controlView as? NSTextField, "\(place) has no text field")
    }

    /// What a text field shows, also while the cursor is in it.
    func text(in place: String) throws -> String {
        let field = try field(place)
        return field.currentEditor()?.string ?? field.stringValue
    }

    /// Whether this text is on the screen.
    func shows(_ text: String) -> Bool { elements.contains { $0.textValue == text || $0.label == text } }

    // MARK: What a person does

    func openWindow() { window = controller.makeWindow() }

    /// Presses a key in the window. With Command, AppKit asks first whether it is a shortcut.
    func press(_ key: UInt16, _ character: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try window.press(key, character, modifiers)
        if !(modifiers.contains(.command) && window.performKeyEquivalent(with: event)) { window.sendEvent(event) }
        layOut()
    }

    /// Keeps a key down, so that macOS sends it again. Returns whether the window keeps it from its controls.
    func hold(_ key: UInt16, _ character: String) throws -> Bool {
        window.performKeyEquivalent(with: try window.press(key, character, isARepeat: true))
    }

    /// Presses the mouse button on the title of the pane, where nothing happens.
    func clickElsewhere() throws {
        window.sendEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 800, y: 580), modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
    }

    /// Comes to the window, which is then in front.
    func comeToWindow() {
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        layOut()
    }

    /// Goes to another app.
    func leaveWindow() {
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        layOut()
    }

    /// Uses a control as VoiceOver does.
    func use(_ name: String, _ action: String = "accessibilityPerformPress",
             sourceLocation: SourceLocation = #_sourceLocation) throws {
        let control = try control(name, sourceLocation: sourceLocation)
        #expect(control.isEnabled == true, "\(name)", sourceLocation: sourceLocation)
        // The answer is a Boolean and no object, so nobody may look at it.
        _ = control.object.perform(NSSelectorFromString(action))
        layOut()
    }

    /// Clicks the upper arrow beside a number. AppKit's accessibility action would stop the run loop of the tests.
    func stepUp(_ name: String) throws {
        let stepper = try #require((control(name).object as? NSCell)?.controlView as? NSStepper, "\(name)")
        stepper.doubleValue += stepper.increment
        #expect(stepper.sendAction(stepper.action, to: stepper.target))
        layOut()
    }

    /// Puts the cursor into the text field of a setting, and selects its text.
    @discardableResult
    func putCursor(in place: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> NSTextView {
        #expect(window.makeFirstResponder(try field(place)), sourceLocation: sourceLocation)
        let text = try #require(window.firstResponder as? NSTextView, sourceLocation: sourceLocation)
        text.selectAll(nil)
        return text
    }

    /// Types over the text of a field.
    func type(_ text: String, in place: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let field = try putCursor(in: place, sourceLocation: sourceLocation)
        field.insertText(text, replacementRange: field.selectedRange())
        layOut()
    }

    /// Goes on typing in the same field.
    func typeOn(_ text: String) throws {
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText(text, replacementRange: field.selectedRange())
        layOut()
    }

    /// Takes a color in the panel of macOS.
    func pick(_ color: String, for name: String) throws {
        let well = try #require(try control(name).object as? NSColorWell)
        well.color = NSColor(themeColor: color)
        well.sendAction(well.action, to: well.target)
        layOut()
    }

    // MARK: The Edit menu

    enum Command: String { case undo = "undo:", redo = "redo:" }

    /// What the menu shows for this command. Nil while it is off.
    func title(of command: Command) -> String? {
        let items = menus.menus.mainMenu.items.compactMap(\.submenu).flatMap(\.items)
        guard let item = items.first(where: { $0.action == Selector(command.rawValue) }),
              window.validateMenuItem(item) else { return nil }
        return item.title
    }

    func choose(_ command: Command, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(title(of: command) != nil, "\(command)", sourceLocation: sourceLocation)
        window.perform(Selector(command.rawValue), with: nil)
        layOut()
    }
}
