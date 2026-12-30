import ArpinoCore
import Foundation

/// Quits the app after macOS has confirmed that every mouse button is up. A button that Arpino holds would stay down
/// without it. If the confirmation does not come in time, the app stays open and says so.
///
/// Then the last change of the settings must reach the file. If that takes long or does not work, the person hears it
/// before the change is lost.
@MainActor
public final class MacQuitCoordinator {
    public enum Failure: Equatable, Sendable {
        /// macOS has not confirmed the release in time.
        case releaseIsLate
        /// A button may still be down.
        case releaseFailed
    }

    /// What the person reads while AppKit waits. Arpino has let go of the keyboard by then, so it can only quit.
    public enum Question: Equatable, Sendable {
        /// The disk takes long. The person can wait or quit.
        case settingsTakeLong
        /// This is why a change is not in the file. The person can only quit.
        case changeIsLost(SettingsFileProblem)
    }

    static let releaseLimit: TimeInterval = 5
    static let writingLimit: TimeInterval = 2

    private enum State: Equatable {
        case running
        /// The number of this attempt. An answer to an earlier one does not count.
        case releasing(attempt: Int)
        case writing
        /// The person reads that a change is lost.
        case explaining
        case approved
    }

    /// What the coordinator needs from the app.
    public struct App {
        var terminate: () -> Void
        var releaseEverything: (@escaping @MainActor @Sendable (SafetyKernelShutdownResult) -> Void) -> Void
        var finishWriting: (@escaping @MainActor (SettingsFileProblem?) -> Void) -> Void
        var ask: (Question, @escaping @MainActor (Bool) -> Void) -> Void
        var closeQuestion: () -> Void
        var after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void
        var didChange: () -> Void
        var reply: (Bool) -> Void

        /// - Parameters:
        ///   - terminate: Tells AppKit that the person wants to quit. AppKit then asks `requestTermination`.
        ///   - releaseEverything: Stops the input and lets go of every button and key.
        ///   - finishWriting: Runs its closure when the settings are in the file, or gives it the reason why not.
        ///   - ask: Shows a question in place of the last one. The answer is true if the person wants to quit.
        ///   - closeQuestion: Takes the question away if there is one. No answer comes any more.
        ///   - after: Runs a closure some seconds later.
        ///   - didChange: The Quit has begun, or it has failed.
        ///   - reply: Gives AppKit the answer that it waits for.
        public init(
            terminate: @escaping () -> Void,
            releaseEverything: @escaping (@escaping @MainActor @Sendable (SafetyKernelShutdownResult) -> Void) -> Void,
            finishWriting: @escaping (@escaping @MainActor (SettingsFileProblem?) -> Void) -> Void,
            ask: @escaping (Question, @escaping @MainActor (Bool) -> Void) -> Void,
            closeQuestion: @escaping () -> Void,
            after: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void,
            didChange: @escaping () -> Void, reply: @escaping (Bool) -> Void
        ) {
            self.terminate = terminate
            self.releaseEverything = releaseEverything
            self.finishWriting = finishWriting
            self.ask = ask
            self.closeQuestion = closeQuestion
            self.after = after
            self.didChange = didChange
            self.reply = reply
        }
    }

    private let app: App
    private var attempts = 0
    private var state = State.running {
        didSet { if (oldValue == .running) != (state == .running) { app.didChange() } }
    }

    public init(app: App) { self.app = app }

    /// The Quit has begun, and nothing has stopped it.
    public var isQuitting: Bool { state != .running }
    /// Why the last Quit did not work. The next one begins without it.
    public private(set) var failure: Failure?

    /// The person chose Quit in a menu. While AppKit waits for the reply, it must not hear of a second Quit: it would
    /// end the app at once, perhaps with a button that is still down.
    public func quit() {
        if state == .running { app.terminate() }
    }

    /// The answer to AppKit. The reply comes later, unless everything is done already.
    public func requestTermination() -> Bool {
        if state == .approved { return true }
        guard state == .running else { return false }
        attempts += 1
        failure = nil
        let attempt = attempts
        state = .releasing(attempt: attempt)
        app.after(Self.releaseLimit) { [weak self] in self?.fail(.releaseIsLate, attempt: attempt) }
        app.releaseEverything { [weak self] result in
            if result == .safeToTerminate { self?.finish(attempt: attempt) }
            else { self?.fail(.releaseFailed, attempt: attempt) }
        }
        return false
    }

    private func fail(_ failure: Failure, attempt: Int) {
        guard state == .releasing(attempt: attempt) else { return }
        self.failure = failure
        state = .running
        app.reply(false)
    }

    private func finish(attempt: Int) {
        guard state == .releasing(attempt: attempt) else { return }
        state = .writing
        app.finishWriting { [weak self] problem in
            guard let self, state == .writing else { return }
            guard let problem else { return approve() }
            state = .explaining
            app.ask(.changeIsLost(problem)) { [weak self] _ in self?.approve() }
        }
        waitForTheSettings()
    }

    private func waitForTheSettings() {
        guard state == .writing else { return }
        app.after(Self.writingLimit) { [weak self] in
            guard let self, state == .writing else { return }
            app.ask(.settingsTakeLong) { [weak self] quits in
                if quits { self?.approve() } else { self?.waitForTheSettings() }
            }
        }
    }

    private func approve() {
        guard state == .writing || state == .explaining else { return }
        state = .approved
        app.closeQuestion()
        app.reply(true)
    }
}
