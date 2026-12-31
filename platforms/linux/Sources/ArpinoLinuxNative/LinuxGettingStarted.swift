import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Dispatch
import Foundation
import Glibc
import MerisiCore

/// Getting Started watches what the listener has already done. The child
/// cannot issue a command, acknowledge a target, or enable pointer output.
public final class LinuxGettingStarted: @unchecked Sendable {
    public enum State { case closed, open, failed }

    private let ui: LinuxUIThread
    private let changed: (State) -> Void
    private var child: Process?
    private var channel: GuideChannel?
    private var offerCancelled = false

    public init(ui: LinuxUIThread, changed: @escaping (State) -> Void) {
        self.ui = ui
        self.changed = changed
    }

    /// Only an ordinary launch can make this offer. Keep the disk sync off
    /// the listener's UI thread and check again after pending desktop events.
    public func offerOnce(root: String?, mayPresent: @escaping @Sendable () -> Bool) {
        guard !offerCancelled, mayPresent() else { return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard LinuxFirstRunWelcome.claim(root: root) else { return }
            ui.post { [self] in
                guard !offerCancelled, mayPresent() else { return }
                show()
            }
        }
    }

    public func cancelOffer() { offerCancelled = true }

    public func show(recordAt root: String? = nil) {
        cancelOffer()
        if child != nil {
            channel?.send(["event": "reopen"])
            return
        }
        guard let folder = linuxProgramFolder(), let feed = LinuxWindowFeed()
        else { changed(.failed); return }
        defer { try? feed.input.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: folder + "/arpino-settings")
        process.arguments = ["--owner-pid", String(getpid()), "--guide"]
        var environment = ProcessInfo.processInfo.environment
        // Expose our own practice target without changing the desktop's
        // accessibility preferences or other applications' environments.
        environment["QT_LINUX_ACCESSIBILITY_ALWAYS_ON"] = "1"
        process.environment = environment
        process.standardInput = feed.input
        process.terminationHandler = { [weak self] ended in
            self?.ui.post { [weak self] in
                guard let self, self.child === ended else { return }
                self.child = nil
                self.channel?.close()
                self.channel = nil
                self.changed(ended.terminationReason == .exit && ended.terminationStatus == 0 ? .closed : .failed)
            }
        }
        do {
            try process.run()
            child = process
            channel = GuideChannel(feed, pid: process.processIdentifier)
            changed(.open)
            // A manual request can be the first visit after a silent login.
            // It always works, even if the preference cannot be written.
            if let root {
                DispatchQueue.global(qos: .utility).async { _ = LinuxFirstRunWelcome.claim(root: root) }
            }
        } catch { changed(.failed) }
    }

    public func close() {
        cancelOffer()
        if let child, child.isRunning { child.terminate() }
        channel?.close()
        channel = nil
        child = nil
    }

    public func update(status: String, actions: Bool, bindings: (ActivationShortcuts, InOverlayActionBindings)?,
                       availability: LinuxGuideAvailability = .ready) {
        guard let channel else { return }
        func instruction(_ gesture: ModifierActivationGesture?, _ chord: InputChord) -> String {
            if let gesture { return gesture.instruction }
            let modifiers: [(PortableModifier, String)] = [(.control, "Ctrl"), (.alt, "Left Alt"),
                                                           (.shift, "Shift"), (.meta, "Super")]
            let keys = modifiers.compactMap { chord.modifiers.contains($0.0) ? $0.1 : nil }
                + [InOverlayActionBindings.displayName(forPhysicalKey: chord.physicalKey)]
            return "Press and release " + keys.joined(separator: "+")
        }
        var message: [String: Any] = ["event": "status", "status": status, "actions": actions,
                                      "availability": availability.rawValue,
                                      "freeKey": KeyLegends.glyph(forKey: "M")]
        if let (opening, keys) = bindings {
            message["display"] = instruction(opening.gestures.display, opening.display)
            message["quick"] = instruction(opening.gestures.quick, opening.quick)
            message["confirm"] = keys.clickKeyName
        }
        channel.send(message)
    }

    public func update(status: String, actions: Bool, keys: LinuxGuideKeys?, availability: LinuxGuideAvailability) {
        guard let channel else { return }
        var message: [String: Any] = ["event": "status", "status": status, "actions": actions,
                                      "availability": availability.rawValue, "freeKey": KeyLegends.glyph(forKey: "M")]
        if let keys {
            message["display"] = keys.display
            message["quick"] = keys.quick
            message["confirm"] = keys.click
        }
        channel.send(message)
    }

    public func preview(_ preview: LinuxGuidePreview, layout: LinuxDisplayLayout?) {
        if case .hidden = preview { channel?.send(["event": "hidden"]); return }
        cancelOffer()
        guard let channel else { return }
        if case .other = preview { channel.send(["event": "other"]); return }
        guard case .mark(let display, let x, let y) = preview,
              let output = layout?.entries.first(where: {
                  WindowsDisplayMapper.displayID(deviceName: $0.output.name) == display
              })?.output else { channel.send(["event": "grid"]); return }
        channel.mark(.init(x: Double(output.logicalX) + x * Double(output.logicalWidth),
                           y: Double(output.logicalY) + y * Double(output.logicalHeight)))
    }

    /// After a successful present or hide, on the UI thread. No control
    /// names, raw keys, search terms or other app's coordinates go to Qt.
    public func presented(_ frame: OverlayFrame?, layout: LinuxDisplayLayout?) {
        if frame != nil { cancelOffer() }
        guard let channel else { return }
        guard let frame else { channel.send(["event": "hidden"]); return }
        guard frame.scope == .pointerSelectedDisplay, frame.quickMode == nil,
              frame.presentationState != .freeMode else { channel.send(["event": "other"]); return }
        guard let mark = frame.guidance?.proposedPoint ?? (frame.presentationState == .targetPreview ? frame.reticle : nil),
              let entry = layout?.entries.first(where: {
                  WindowsDisplayMapper.displayID(deviceName: $0.output.name) == frame.displayID
              }) else { channel.send(["event": "grid"]); return }
        let screen = entry.output
        let inset = OverlayGeometry.fieldInset
        let point = DesktopPoint(x: Double(screen.logicalX) + inset + mark.x * (Double(screen.logicalWidth) - 2 * inset),
                                 y: Double(screen.logicalY) + inset + mark.y * (Double(screen.logicalHeight) - 2 * inset))
        channel.mark(point)
    }

    /// The UI thread gets this only after a real primary button-up was sent.
    public func released(at time: UInt64) { channel?.released(at: time) }
}

/// A dedicated queue preserves feedback order. A slow guide or compositor
/// cannot stall the shortcut, input, overlay, or pointer threads. The extra
/// read-only KWin connection exists only while practising and never borrows
/// or replaces the live Window Grid / Guided watch.
private final class GuideChannel: @unchecked Sendable {
    private let output: LinuxWindowFeed
    private let pid: Int32
    private let queue = DispatchQueue(label: "works.merisi.arpino.guide")
    private var cursor: LinuxKWinCursor?
    private var watch: Int32 = 0

    init(_ output: LinuxWindowFeed, pid: Int32) {
        self.output = output
        self.pid = pid
    }

    func close() {
        queue.async { [self] in cursor?.stop(); cursor = nil; output.close() }
    }

    func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        queue.async { [self] in output.send(data) }
    }

    func mark(_ point: DesktopPoint) {
        queue.async { [self] in
            report(["event": "marked"], at: point)
        }
    }

    // A mouse click and an unrelated release in another app must not
    // complete practice. Check KWin's cursor and the front client again.
    func released(at time: UInt64) {
        queue.async { [self] in
            guard nowNanoseconds() &- time <= 450_000_000 else { return }
            if cursor == nil { cursor = try? LinuxKWinCursor() }
            guard let position = cursor?.position(within: 0.1) else { return }
            report(["event": "released", "time": time / 1_000_000],
                   at: DesktopPoint(x: Double(position.x), y: Double(position.y)), requireCursor: true)
        }
    }

    private func report(_ event: [String: Any], at point: DesktopPoint, requireCursor: Bool = false) {
        var message = event
        if let frame = client(at: point, requireCursor: requireCursor) {
            message["x"] = point.x - frame.x
            message["y"] = point.y - frame.y
            message["width"] = frame.width
            message["height"] = frame.height
        } else if requireCursor { return }
        if let data = try? JSONSerialization.data(withJSONObject: message) { output.send(data) }
    }

    private func client(at point: DesktopPoint, requireCursor: Bool) -> DesktopRect? {
        if cursor == nil { cursor = try? LinuxKWinCursor() }
        guard let cursor else { return nil }
        cursor.setNeeded(true)
        watch = watch == .max ? 1 : watch + 1
        defer { cursor.windows.unwatch(watch); cursor.setNeeded(false) }
        guard let frame = cursor.windows.watch(watch, changed: {}),
              let client = cursor.windows.client(watch), client.pid == pid, client.frame.contains(point),
              cursor.windows.check(watch, at: point, cursorAt: requireCursor ? point : nil) == frame else { return nil }
        return client.frame
    }
}
