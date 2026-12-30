import AppKit
import SwiftUI

/// The help with the permission: a small window beside System Settings with the steps. Without it, many people do not
/// find the way, and since macOS 27.3 the blue button there is the wrong one.
///
/// It is there only while the person is in System Settings, moves along with it, and never takes the keys. It ends when
/// the permission is there, when the person closes it, or when they stay away from System Settings for long. Otherwise
/// it would come back days later, beside another page.
@MainActor
public final class PermissionHelp: NSObject, NSWindowDelegate {
    // What the help needs from macOS. Tests put their own answers here.
    var settingsFrame = { PermissionHelp.settingsFrameInFront() }
    var screens = { NSScreen.screens.map(\.visibleFrame) }
    var show = { (panel: NSPanel) in panel.orderFrontRegardless() }
    /// A clock that also runs while the Mac sleeps.
    var now = { ContinuousClock.now }
    var page = PermissionPage.current

    /// What macOS allows now. The window shows the steps for it.
    public var permission = MacPermission.missing {
        didSet {
            if permission == .granted { end() } else if permission != oldValue { showSteps() }
        }
    }

    /// Only while it is on the screen.
    private(set) var panel: NSPanel?
    private var frameBeside: CGRect?
    private var timer: Timer?
    /// When the person was in System Settings for the last time, or when the help began.
    private var lastVisit = ContinuousClock.now
    static let patience: Duration = .seconds(10 * 60)

    public var isActive: Bool { timer != nil }

    public func begin() {
        lastVisit = now()
        timer?.invalidate()
        // macOS does not say when the window of another app opens or moves.
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        follow()
    }

    public func end() {
        timer?.invalidate()
        timer = nil
        hide()
    }

    /// The person has closed the window.
    public func windowWillClose(_ notification: Notification) { end() }

    func follow() {
        guard let settings = settingsFrame(),
              let screen = screens().max(by: { $0.intersection(settings).area < $1.intersection(settings).area })
        else { return now() - lastVisit < Self.patience ? hide() : end() }
        lastVisit = now()
        // The person may have moved the help, so it stays there until System Settings moves.
        guard settings != frameBeside else { return }
        frameBeside = settings
        let panel = panel ?? makePanel()
        panel.setFrame(Self.place(panel.frame.size, beside: settings, on: screen), display: true)
        if self.panel == nil {
            self.panel = panel
            show(panel)
        }
    }

    private func hide() {
        panel?.orderOut(nil)
        panel = nil
        frameBeside = nil
    }

    /// The steps have changed while the window is open. Its upper edge stays where it is.
    private func showSteps() {
        guard let panel else { return }
        let content = makeContent()
        let size = panel.frameRect(forContentRect: CGRect(origin: .zero, size: content.fittingSize)).size
        panel.contentView = content
        panel.setFrame(CGRect(x: panel.frame.minX, y: panel.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func makeContent() -> NSView {
        NSHostingView(rootView: PermissionHelpView(
            steps: PermissionSteps(for: permission, on: page, appName: Self.nameInTheList())))
    }

    private func makePanel() -> NSPanel {
        let content = makeContent()
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: content.fittingSize),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.title = "Arpino"
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        return panel
    }

    /// The list of System Settings shows the file name of the app.
    static func nameInTheList(_ bundle: Bundle = .main) -> String {
        FileManager.default.displayName(atPath: bundle.bundlePath).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: System Settings

    /// On the side that has room, with the upper edges in line. Without room, over the lower right corner.
    static func place(_ size: CGSize, beside settings: CGRect, on screen: CGRect) -> CGRect {
        let gap: CGFloat = 12
        let origin = if settings.maxX + gap + size.width <= screen.maxX {
            CGPoint(x: settings.maxX + gap, y: settings.maxY - size.height)
        } else if settings.minX - gap - size.width >= screen.minX {
            CGPoint(x: settings.minX - gap - size.width, y: settings.maxY - size.height)
        } else {
            CGPoint(x: min(settings.maxX, screen.maxX) - gap - size.width, y: settings.minY + gap)
        }
        return CGRect(origin: origin, size: size).kept(on: screen)
    }

    private static var settings: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
    }

    /// macOS asks for the password in an app of its own, which has no Dock icon. The person is still in System Settings
    /// then.
    static var settingsIsInFront: Bool {
        guard let settings, let front = NSWorkspace.shared.frontmostApplication else { return false }
        return front == settings || front.activationPolicy != .regular && front != .current
    }

    /// The largest window of System Settings. This reads only places and owners of windows, which needs no permission.
    private static func settingsFrameInFront() -> CGRect? {
        guard settingsIsInFront, let settings, let primary = NSScreen.screens.first?.frame,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[CFString: Any]]
        else { return nil }
        return windows
            .filter { $0[kCGWindowOwnerPID] as? pid_t == settings.processIdentifier && $0[kCGWindowLayer] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
            .max { $0.area < $1.area }
            // The list counts from the top of the first display, and AppKit from its bottom.
            .map { CGRect(x: $0.minX, y: primary.height - $0.maxY, width: $0.width, height: $0.height) }
    }
}

/// What the help says. Two asterisks stand around the name of a button.
struct PermissionSteps: Equatable {
    let title: String
    var steps: [String] = []
    let notes: [String]
    /// What VoiceOver says for the icon.
    let icon: String

    init(for permission: MacPermission, on page: PermissionPage, appName: String) {
        icon = "Icon of \(appName), to drag into System Settings"
        guard let buttons = page.buttons else {
            title = "In \(page.name), turn on \(appName)."
            notes = ["On already? The entry is from another build. Select it, click −, and drag this icon into the "
                        + "list.",
                     "Not in the list? Drag this icon into it.",
                     "Still missing? Quit System Settings, then open this page from Arpino again."]
            return
        }
        if permission == .onlySomeApps {
            title = "\(appName) needs all apps, not only some."
            // The list of the wrong button lies over the right one, and has a button − too.
            steps = ["If a list of apps is still open, click **Done**.",
                     "Select \(appName) in the list, and click **−**.", "Enter your password."]
            notes = ["After that, you can add \(appName) again. The next steps then appear here."]
            return
        }
        title = "Add \(appName) to the list."
        steps = ["Click **+** below the list, then \(appName).",
                 "Click **\(buttons.override)**, not the blue button.",
                 "Click OK at every warning, and scroll down for the last ones. Then click **\(buttons.allow)**.",
                 "Enter your password."]
        notes = ["In the list already? The entry is from another build. Select it, click −, and start with step 1.",
                 "Did + open a file dialog? Drag this icon into it, and click Add.",
                 "The warnings name everything that an app could do with this permission. Arpino needs it to hear its "
                    + "keys, to find controls, and to click. It has no network code."]
    }
}

struct PermissionHelpView: View {
    let steps: PermissionSteps

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                    .accessibilityLabel(steps.icon)
                Text(steps.title).font(.headline)
            }
            ForEach(Array(steps.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(LocalizedStringKey(step))
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(steps.notes, id: \.self) { Text($0).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }
}

extension CGRect {
    var area: CGFloat { width * height }

    /// Moved so that it is inside the screen. If it is too large for that, the title bar stays visible.
    func kept(on screen: CGRect) -> CGRect {
        CGRect(
            x: max(screen.minX, min(minX, screen.maxX - width)),
            y: min(max(screen.minY, minY), screen.maxY - height),
            width: width, height: height)
    }
}
