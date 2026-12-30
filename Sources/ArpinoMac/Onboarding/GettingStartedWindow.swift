import AppKit
import ArpinoCore
import SwiftUI

/// The Getting Started window. It opens by itself at the first launch, and at every launch without the permission. The
/// menu brings it back, and so does a second start of the app.
@MainActor
public final class GettingStartedWindow: NSObject, NSWindowDelegate {
    private static let wasShownKey = "gettingStartedWasShown"
    /// The person has done every row once, so later launches show them as done.
    private static let isDoneKey = "gettingStartedIsDone"

    private let facts: () -> GettingStartedState.Facts
    private let perform: (AppMenus.Command) -> Void

    // What the window needs from macOS. Tests put their own answers here.
    var defaults = UserDefaults.standard
    var uptime = { ProcessInfo.processInfo.systemUptime }
    var settingsIsInFront = { PermissionHelp.settingsIsInFront }
    var bringToFront = { (window: NSWindow) in
        window.makeKeyAndOrderFront(nil)
        // Arpino has no Dock icon, so it must make itself the active app.
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private lazy var state: GettingStartedState = {
        let isDone = defaults.bool(forKey: Self.isDoneKey)
        return GettingStartedState(facts: facts(), hasOpenedGrid: isDone, lastPress: isDone ? .arpino : nil)
    }()
    private(set) var window: NSWindow?
    private var content: FirstClickHostingView?
    private var timer: Timer?
    private var modeIsOpen = false
    private var modeClosedAt = -TimeInterval.infinity

    /// - Parameters:
    ///   - facts: What is true now. The window asks again and again while it is open.
    ///   - perform: Carries out the command of a button.
    public init(facts: @escaping () -> GettingStartedState.Facts, perform: @escaping (AppMenus.Command) -> Void) {
        self.facts = facts
        self.perform = perform
    }

    var isShowing: Bool { window != nil }

    /// What the window shows now. Nil while it is closed.
    var shownState: GettingStartedState? { content?.rootView.state }

    /// Without the permission, for example after a build with another signature, no key would do anything, and nothing
    /// would say why.
    public func showAtLaunch() {
        if !defaults.bool(forKey: Self.wasShownKey) || facts().permission != .granted { show() }
    }

    public func show() {
        let window = window ?? makeWindow()
        refresh()
        // A temporary copy asks the person to move the app. The launch after that is the first one that counts.
        if !state.facts.isTemporaryCopy { defaults.set(true, forKey: Self.wasShownKey) }
        bringToFront(window)
        // The first control would have the focus from the start, and Space would press it.
        window.makeFirstResponder(nil)
    }

    /// Takes in what is true now. While a mode is open, the window stays as it is, so that nothing moves under the
    /// grid.
    public func refresh() {
        guard let window, let content, !modeIsOpen else { return }
        let permissionWasMissing = state.facts.permission != .granted
        state.facts = facts()
        if shownState != state {
            // The focus would go from a control that disappears to the next one, and Space would press that.
            if shownState?.firstOpenRow != state.firstOpenRow { window.makeFirstResponder(nil) }
            content.rootView = makeView()
            fit(window, topLeft: CGPoint(x: window.frame.minX, y: window.frame.maxY), on: window.screen)
        }
        // The person has just given the permission, and is still in System Settings.
        if permissionWasMissing, state.facts.permission == .granted, settingsIsInFront() { bringToFront(window) }
    }

    // MARK: What the person does

    /// The presenter calls this with every frame that is on the screen, and with nil when the overlay goes.
    public func overlayChanged(_ frame: OverlayFrame?) {
        if let frame {
            modeIsOpen = true
            if frame.quickMode == nil, frame.freeMode == nil, !state.hasOpenedGrid {
                state.hasOpenedGrid = true
                rememberIfDone()
            }
        } else if modeIsOpen {
            modeIsOpen = false
            modeClosedAt = uptime()
            refresh()
        }
    }

    func yellowButtonPressed(by event: CGEvent?) {
        guard state.lastPress != .arpino else { return }
        state.lastPress = .init(event)
        rememberIfDone()
        refresh()
    }

    private func rememberIfDone() {
        if state.hasOpenedGrid, state.lastPress == .arpino { defaults.set(true, forKey: Self.isDoneKey) }
    }

    /// Escape closes the window, but not if it was meant for the grid. Many people press it twice.
    private func escapePressed() {
        if !modeIsOpen, uptime() - modeClosedAt > 1 { window?.close() }
    }

    // MARK: The window

    private func makeWindow() -> NSWindow {
        state.facts = facts()
        let content = FirstClickHostingView(rootView: makeView())
        let window = WindowWithEscape(
            contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Getting Started"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.delegate = self
        window.escapePressed = { [weak self] in self?.escapePressed() }
        self.window = window
        self.content = content
        // The grid opens on the display with the pointer.
        fit(window, topLeft: nil, on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
        // macOS does not say when secure typing begins or ends.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        return window
    }

    private func makeView() -> GettingStartedView {
        GettingStartedView(state: state, perform: perform) { [weak self] in
            self?.yellowButtonPressed(by: NSApplication.shared.currentEvent?.cgEvent)
        }
    }

    private func fit(_ window: NSWindow, topLeft: CGPoint?, on screen: NSScreen?) {
        guard let content, let screen = screen ?? .main else { return }
        let size = window.frameRect(forContentRect: CGRect(origin: .zero, size: content.fittingSize)).size
        window.setFrame(Self.frame(of: size, topLeft: topLeft, on: screen.visibleFrame), display: true)
    }

    /// The window opens in the middle, a little above the center. Later it grows and shrinks at its lower edge.
    static func frame(of size: CGSize, topLeft: CGPoint?, on screen: CGRect) -> CGRect {
        let topLeft = topLeft ?? CGPoint(
            x: screen.midX - size.width / 2, y: screen.maxY - max(0, screen.height - size.height) / 3)
        return CGRect(origin: CGPoint(x: topLeft.x, y: topLeft.y - size.height), size: size).kept(on: screen)
    }

    public func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        window = nil
        content = nil
        if state.lastPress != .arpino { state.lastPress = nil }
    }
}

private final class WindowWithEscape: NSWindow {
    var escapePressed: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { escapePressed?() }
}

/// A click from the grid can arrive while another app is active. Without this, it would only activate the window.
private final class FirstClickHostingView: NSHostingView<GettingStartedView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
