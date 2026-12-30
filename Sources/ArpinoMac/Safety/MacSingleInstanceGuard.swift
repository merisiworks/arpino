import AppKit
import os

/// Keeps one copy of Arpino running. Two copies would both listen to the keyboard, and a Pause in one could not release
/// a button that the other holds.
///
/// macOS gives the name of a message port to one process at a time, and takes it back when that process ends, even
/// after a crash. The copy that has the name runs. A copy that starts later uses the port to ask one question: which
/// build are you, and are you quitting? The official app and a build from source share the name.
public enum MacSingleInstanceGuard {
    /// A build as people see it.
    public struct Build: Codable, Equatable, Sendable {
        var identifier: String
        var version: String
        var number: String

        init(identifier: String, version: String, number: String) {
            self.identifier = identifier
            self.version = version
            self.number = number
        }

        public init?(infoDictionary: [String: Any]?) {
            guard let identifier = infoDictionary?["CFBundleIdentifier"] as? String,
                  let version = infoDictionary?["CFBundleShortVersionString"] as? String,
                  let number = infoDictionary?["CFBundleVersion"] as? String
            else { return nil }
            self.init(identifier: identifier, version: version, number: number)
        }
    }

    /// What the running copy says about itself.
    struct Answer: Codable, Equatable, Sendable {
        var processIdentifier: Int32
        var build: Build?
        var isQuitting: Bool
    }

    enum Reply: Equatable {
        case answer(Answer)
        /// A copy has the name, but its main thread does not answer.
        case silence
        /// No copy has the name now.
        case nobody
    }

    /// What a starting copy does outside its own process.
    @MainActor
    struct Actions {
        /// Takes the name. False if another process has it, or if macOS refuses.
        var takeName: () -> Bool
        var ask: () -> Reply
        /// Opens the app of the running copy again. False if that copy did not come forward.
        var bringForward: (Int32) -> Bool
        /// Shows a message until the person chooses OK.
        var tell: (_ title: String, _ message: String) -> Void
        var pause: () -> Void
    }

    /// Ten seconds, with the pause of `yieldToRunningCopy`. A Quit waits at most five for the buttons that Arpino
    /// holds. It takes longer only if the disk of the settings file is slow, or if the person must answer a question.
    static let attempts = 100

    /// True if this copy may run.
    @MainActor
    static func mayRun(_ own: Build?, _ actions: Actions) -> Bool {
        var last = Reply.nobody
        for _ in 0..<attempts {
            if actions.takeName() { return true }
            last = actions.ask()
            switch last {
            case .nobody: break
            case .answer(let running) where running.isQuitting: break
            case .silence:
                actions.tell("Arpino is already running", "It didn't answer. " + wayToItsMenu)
                return actions.takeName()
            case .answer(let running):
                let cameForward = actions.bringForward(running.processIdentifier)
                if running.build != own {
                    let name = running.build.map { "Arpino \($0.version)" } ?? "Arpino"
                    actions.tell("\(name) is already running",
                                 "Quit it from its menu, and then choose OK to open this version.")
                } else if !cameForward {
                    actions.tell("Arpino is already running", wayToItsMenu)
                } else {
                    return false
                }
                // The person may have quit the other copy before OK.
                return actions.takeName()
            }
            actions.pause()
        }
        if last == .nobody {
            actions.tell("Arpino couldn't start",
                         "macOS didn't let Arpino check that only one copy runs. Restart your Mac, and then open "
                             + "Arpino again.")
        } else {
            actions.tell("Arpino is still quitting", "Wait a moment, and then open it again.")
        }
        return actions.takeName()
    }

    static let wayToItsMenu = "To reach its menu, press ⌃F8 (Fn+⌃F8 on a laptop) and move to the Arpino icon in the "
        + "menu bar. If that doesn't work, quit Arpino in Activity Monitor, and then open it again."

    // MARK: The port

    /// A name that this process has until the port goes away.
    @MainActor
    final class Port {
        private let answer: () -> Answer
        private var port: CFMessagePort?

        /// Nil if another process has the name. `answer` runs on the main thread, also while a menu or an alert is
        /// open.
        init?(name: String, answer: @escaping () -> Answer) {
            self.answer = answer
            var context = CFMessagePortContext()
            context.info = Unmanaged.passUnretained(self).toOpaque()
            var isTaken: DarwinBoolean = false
            let created = CFMessagePortCreateLocal(nil, name as CFString, { _, _, _, info in
                let answer = MainActor.assumeIsolated {
                    try? JSONEncoder().encode(Unmanaged<Port>.fromOpaque(info!).takeUnretainedValue().answer())
                }
                return answer.map { Unmanaged.passRetained($0 as CFData) }
            }, &context, &isTaken)
            guard let created, !isTaken.boolValue else { return nil }
            port = created
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, created, 0), .commonModes)
        }

        isolated deinit { if let port { CFMessagePortInvalidate(port) } }
    }

    /// Asks the copy that has the name. It answers when its main thread is free.
    static func ask(_ name: String, timeout: CFTimeInterval = 3) -> Reply {
        guard let port = CFMessagePortCreateRemote(nil, name as CFString) else { return .nobody }
        var data: Unmanaged<CFData>?
        // A mode of its own, so that nothing else runs on this thread in the meantime.
        let status = CFMessagePortSendRequest(
            port, 0, nil, timeout, timeout, "works.merisi.arpino.question" as CFString, &data)
        let answer = data?.takeRetainedValue() as Data?
        switch status {
        case kCFMessagePortSuccess:
            return answer.flatMap { try? JSONDecoder().decode(Answer.self, from: $0) }.map(Reply.answer) ?? .silence
        case kCFMessagePortSendTimeout, kCFMessagePortReceiveTimeout: return .silence
        default: return .nobody
        }
    }

    // MARK: Launch

    @MainActor private static var port: Port?
    @MainActor private static var isQuitting = false

    /// Takes the name, or brings the running copy forward. True when this process must quit. Call it first: before the
    /// app makes a keyboard tap, asks for a permission or changes the login item.
    @MainActor
    public static func yieldToRunningCopy() -> Bool {
        let name = "works.merisi.arpino.owner.\(getuid())"
        let own = Build(infoDictionary: Bundle.main.infoDictionary)
        return !mayRun(own, Actions(
            takeName: {
                port = Port(name: name) {
                    Answer(processIdentifier: getpid(), build: own, isQuitting: isQuitting)
                }
                return port != nil
            },
            ask: { ask(name) },
            bringForward: bringForward,
            tell: tell,
            pause: { usleep(100_000) }))
    }

    /// A copy that is opened while this one quits waits for its end.
    @MainActor
    public static func noteQuitting(_ isQuitting: Bool) { self.isQuitting = isQuitting }

    /// macOS brings a running app forward when it is opened again. The app then shows Getting Started.
    private static func bringForward(_ processIdentifier: Int32) -> Bool {
        guard let url = NSRunningApplication(processIdentifier: processIdentifier)?.bundleURL else { return false }
        let opened = OSAllocatedUnfairLock<Int32?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
            opened.withLock { $0 = app?.processIdentifier }
            done.signal()
        }
        return done.wait(timeout: .now() + 3) == .success && opened.withLock { $0 } == processIdentifier
    }

    @MainActor
    private static func tell(_ title: String, _ message: String) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
