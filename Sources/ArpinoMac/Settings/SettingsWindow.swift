import AppKit
import ArpinoCore
import SwiftUI

/// The Settings window. It hands keys to a recorder that listens, and decides what Undo belongs to.
@MainActor
final class SettingsWindow: NSWindow {
    private let editor: SettingsEditor

    init(editor: SettingsEditor) {
        self.editor = editor
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        title = "Arpino Settings"
        isReleasedWhenClosed = false
        let content = NSHostingController(rootView: SettingsView(editor: editor).frame(minWidth: 860, minHeight: 540))
        // A pane must not resize the window.
        content.sizingOptions = .minSize
        contentViewController = content
        setContentSize(NSSize(width: 900, height: 600))
        center()
        editor.forgetTyping = { [weak self] in self?.typing?.removeAllActions() }
    }

    // MARK: Keys

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, recorderTakes(event) { return }
        // With a click, the person turns to something else.
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { editor.stopRecording() }
        super.sendEvent(event)
    }

    /// Keys with Command come here first, and only then to the menus.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        recorderTakes(event) || super.performKeyEquivalent(with: event)
    }

    /// The key that a recorder has taken last. A person can hold it for longer.
    private var recordedKey: UInt16?

    private func recorderTakes(_ event: NSEvent) -> Bool {
        // The key that started the recording can still be down too.
        if event.isARepeat { return editor.recording != nil || event.keyCode == recordedKey }
        recordedKey = editor.recording == nil ? nil : event.keyCode
        guard editor.recording != nil else { return false }
        editor.record(event.cgEvent.flatMap { MacInputEventAdapter.normalized(from: $0) })
        return true
    }

    /// The focus goes to another control.
    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if responder !== firstResponder { editor.stopRecording() }
        return super.makeFirstResponder(responder)
    }

    /// No view has used the key. A text field gives Escape to `cancelOperation` by itself.
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}" { cancelOperation(nil) } else { super.keyDown(with: event) }
    }

    /// Escape drops what is not saved. Without that, it closes the window.
    override func cancelOperation(_ sender: Any?) {
        if !editor.dropWhatWaits() { performClose(sender) }
    }

    // MARK: Undo

    /// The text field with the cursor.
    private var typingText: NSTextView? {
        guard let text = firstResponder as? NSTextView, text.isFieldEditor else { return nil }
        return text
    }

    /// Its own history. Each step of the settings empties it.
    private var typing: UndoManager? { typingText?.undoManager }

    /// If a setting changes, SwiftUI puts its new text into the field and notes this as a step of the field. Nobody has
    /// typed that. So the history of the field counts only while its text is not saved.
    private var undoesTyping: Bool {
        typing?.canUndo == true && editor.typed.values.contains { $0.text == typingText?.string }
    }
    private var redoesTyping: Bool { typing?.canRedo == true }

    @objc func undo(_ sender: Any?) {
        guard undoesTyping else { return editor.undo() }
        typing?.undo()
        // SwiftUI does not look at the text while a step is taken back, so it hears of the change after that.
        typingText?.didChangeText()
    }

    @objc func redo(_ sender: Any?) {
        guard redoesTyping else { return editor.redo() }
        typing?.redo()
        typingText?.didChangeText()
    }

    /// Nil if there is nothing to take back.
    private var undoTitle: String? {
        undoesTyping ? typing?.undoMenuItemTitle : editor.undoName.map { "Undo \($0)" }
    }

    private var redoTitle: String? {
        redoesTyping ? typing?.redoMenuItemTitle : editor.redoName.map { "Redo \($0)" }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let title: String?
        switch item.action {
        case #selector(undo(_:)): (title, item.title) = (undoTitle, undoTitle ?? "Undo")
        case #selector(redo(_:)): (title, item.title) = (redoTitle, redoTitle ?? "Redo")
        default: return super.validateMenuItem(item)
        }
        return title != nil
    }
}

/// Opens and closes the Settings window. The pane and the Undo history stay for the next time.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    let editor: SettingsEditor
    /// Nil while it is closed.
    private(set) var window: SettingsWindow?

    /// - Parameter recordingChanged: Gets true when a recorder begins to listen for a key, and false when it ends.
    public convenience init(store: SettingsStore, recordingChanged: @escaping (Bool) -> Void) {
        self.init(editor: SettingsEditor(store: store, recordingChanged: recordingChanged))
    }

    init(editor: SettingsEditor) {
        self.editor = editor
        super.init()
    }

    public func show() {
        let window = window ?? makeWindow()
        // With this name, macOS remembers the place of the window.
        window.setFrameAutosaveName("ArpinoSettings")
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func makeWindow() -> SettingsWindow {
        let window = SettingsWindow(editor: editor)
        window.delegate = self
        self.window = window
        return window
    }

    /// The names on the keys have changed.
    public func keyboardLayoutChanged() { editor.keyboardLayoutChanged() }

    /// Another app has the keys for Pause and Resume, or has them no longer.
    public func showPauseKeys(areTaken: Bool) { editor.pauseKeysAreTaken = areTaken }

    /// Arpino quits. A text that is still in its field counts too.
    public func finish() {
        window?.makeFirstResponder(nil)
        editor.finish()
    }

    // MARK: The delegate

    public func windowDidBecomeKey(_ notification: Notification) {
        // The settings can have changed without news, for example on a disk that was not there. Or the person has just
        // unlocked a folder above them.
        editor.store.reload()
        editor.hasFocus = true
    }

    /// The person goes to another app, perhaps to try a setting there.
    public func windowDidResignKey(_ notification: Notification) {
        editor.hasFocus = false
        editor.takeWhatWaits()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        editor.hasFocus = false
        finish()
        self.window = nil
        window.delegate = nil
        window.contentViewController = nil
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        // AppKit still uses the window until this event is over.
        DispatchQueue.main.async { withExtendedLifetime(window) {} }
    }
}
