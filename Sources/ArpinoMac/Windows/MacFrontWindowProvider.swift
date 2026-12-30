import ApplicationServices
import ArpinoCore
import Foundation

/// Finds the front window for the runtime, and says when it changes. A mode can then open in this window.
///
/// The window of another app can change without a report. So the provider looks several times a second whether macOS
/// still shows it in its place. And right before each click in it, it looks once more whether it is still the front
/// window, and whether the click reaches it.
public final class MacFrontWindowProvider: RuntimeFrontWindowProviding, @unchecked Sendable {
    /// The time between two looks for a window.
    private static let pauseBetweenLooks: UInt64 = 20_000_000
    /// If the app in front still names no window after this time, it has none. An app that does not answer at all can
    /// just have woken up, so it gets all the time that there is.
    private static let longestWithoutAWindow: UInt64 = 500_000_000
    /// An app tells at once where its new window will be. But the window can need 0.4 seconds to grow to this size, and
    /// 0.7 seconds to come out of full screen. After this time, macOS shows it somewhere else for good, for example in
    /// Mission Control.
    private static let longestWay: UInt64 = 1_000_000_000
    private static let longestLastLook: UInt64 = 500_000_000
    /// The time between two looks at the place of the window while a mode is open in it.
    static let pauseBetweenPlaces: UInt64 = 250_000_000

    private let reads: any AccessibilityReading
    /// The window that gets a click at a point. The answer may take this many nanoseconds.
    private let windowOnTop: @Sendable (DesktopPoint, _ nanoseconds: UInt64) -> WindowOnTop?
    private let now: @Sendable () -> UInt64
    private let pause: @Sendable (UInt64) -> Void
    /// Does something after this many nanoseconds, on the queue.
    private let later: @Sendable (UInt64, @escaping @Sendable () -> Void) -> Void
    /// The questions to the apps wait for their answers, so they do not run on the main thread.
    private let queue = DispatchQueue(label: "works.merisi.arpino.front-window", qos: .userInteractive)
    /// Numbers the windows, so that the overlay can tell two of them apart. Only the queue uses it.
    private var windowNumber: UInt64 = 0
    /// The last window that has not come to its place. The next search in it does not wait for that again. Only the
    /// queue uses it.
    private var windowElsewhere: AXUIElement?

    public convenience init() { self.init(reads: LiveAccessibilityReads()) }

    init(
        reads: any AccessibilityReading,
        windowOnTop: @escaping @Sendable (DesktopPoint, UInt64) -> WindowOnTop? = WindowOnTop.at(_:within:),
        now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        pause: @escaping @Sendable (UInt64) -> Void = { usleep(UInt32($0 / 1_000)) },
        later: (@Sendable (UInt64, @escaping @Sendable () -> Void) -> Void)? = nil
    ) {
        self.reads = reads
        self.windowOnTop = windowOnTop
        self.now = now
        self.pause = pause
        self.later = later ?? { [queue] in
            queue.asyncAfter(deadline: .now() + .nanoseconds(Int($0)), execute: $1)
        }
    }

    public func acquire(
        in displays: DisplaySnapshot,
        within nanoseconds: UInt64,
        invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (Result<any RuntimeWindow, RuntimeWindowFailure>) -> Void
    ) -> any RuntimeCancellation {
        let use = WindowUse(changed: invalidated), questions = questions(for: use, during: nanoseconds)
        queue.async { [self] in
            if let window = findWindow(for: use, on: displays, questions) { completion(window) }
        }
        return use
    }

    private typealias Answer = Result<any RuntimeWindow, RuntimeWindowFailure>

    /// Nil if the runtime does not wait for the window anymore.
    private func findWindow(
        for use: WindowUse, on displays: DisplaySnapshot, _ questions: AppQuestions
    ) -> Answer? {
        var first: FrontWindow?, isReplacement = false
        func look() -> FrontWindow? {
            guard let window = questions.frontWindow() else { return nil }
            if let first, first != window { isReplacement = true }
            first = first ?? window
            return window
        }
        /// Nil if the window has changed before its app could report that.
        func open(_ window: FrontWindow, _ onScreen: [WindowOnTop]) -> Answer? {
            let observation = reads.observe(window) { [weak use] in use?.windowHasChanged() }
            guard look() == window, use.begin(with: observation) else {
                observation.cancel()
                return nil
            }
            let numbers = window.numbers(in: onScreen)
            windowNumber += 1
            windowElsewhere = numbers.isEmpty ? window.element : nil
            watchThePlace(of: window, numbers, for: use)
            return Result { [windowNumber, isReplacement] () throws(RuntimeWindowFailure) in
                OpenWindow(window, try OverlayGeometry(window: windowNumber, frame: window.frame, on: displays),
                           isReplacement: isReplacement, number: numbers.count == 1 ? numbers.first : nil,
                           seen: Set(onScreen.map(\.number)), use, self)
            }
        }
        /// What the last look has found, and since when the looks find the same.
        var last: (window: FrontWindow?, since: UInt64)?
        while questions.isRunning {
            use.look()
            // The person has perhaps not seen what opens after this.
            let onScreen = reads.windowsOnScreen()
            let window = look(), time = now(), since = last?.window == window ? last?.since ?? time : time
            last = (window, since)
            if time - since >= patience(with: window, onScreen) {
                guard let window else { break }
                if let result = open(window, onScreen) { return result }
            }
            pause(Self.pauseBetweenLooks)
        }
        return use.isCurrent ? .failure(.unavailable) : nil
    }

    /// How long the search waits for something better than this window, or than none.
    private func patience(with window: FrontWindow?, _ onScreen: [WindowOnTop]) -> UInt64 {
        guard let window else { return Self.longestWithoutAWindow }
        return window.numbers(in: onScreen).isEmpty && window.element != windowElsewhere ? Self.longestWay : 0
    }

    /// In Mission Control, and while macOS shows the desktop, the windows lie elsewhere, and no app reports that. The
    /// labels would then stand over something else. When the windows come back, that is a change too.
    private func watchThePlace(of window: FrontWindow, _ numbers: Set<Int>, for use: WindowUse) {
        later(Self.pauseBetweenPlaces) { [weak self, weak use] in
            guard let self, let use, use.isCurrent else { return }
            guard window.numbers(in: reads.windowsOnScreen()) == numbers else { return use.windowHasChanged() }
            watchThePlace(of: window, numbers, for: use)
        }
    }

    /// The last look before a click at this point, on the thread of the click. False if the window has changed, or if
    /// the click goes into another one. That can be a panel of the same app, which lies in front without the keys, or a
    /// popover that has just opened.
    fileprivate func isOnTop(_ open: OpenWindow, at point: DesktopPoint) -> Bool {
        let window = open.window, questions = questions(for: open.use, during: Self.longestLastLook)
        guard questions.frontWindow() == window, open.use.isCurrent,
              let top = windowOnTop(point, questions.timeLeft), top.process == window.process else { return false }
        if top.number == open.number { return true }
        // For an open menu of Arpino itself, macOS lists another number.
        return (open.seen.contains(top.number) || top.process == getpid()) && questions.isIn(window, at: point)
    }

    private func questions(for use: WindowUse, during time: UInt64) -> AppQuestions {
        AppQuestions(reads: reads, now: now, pause: pause, isWanted: { use.isCurrent }, end: now() + time)
    }
}

private extension FrontWindow {
    /// The numbers that macOS can have for the window. Mostly only the front window has its frame, and that proves it.
    /// But an app can lay a panel exactly over its window. And there is none while macOS has the window elsewhere.
    func numbers(in windows: [WindowOnTop]) -> Set<Int> { Set(windows.filter(canBe).map(\.number)) }
}

/// One use of the front window, from the request of the runtime to its end. Any thread can end it, once.
private final class WindowUse: RuntimeCancellation, @unchecked Sendable {
    private enum State {
        /// The provider looks at a window, and its app can report a change in the middle of that.
        case searching(hasChanged: Bool)
        /// The window is found, and its app reports the changes.
        case open(MacCancellation)
        case ended
    }

    private let lock = NSLock()
    private var state = State.searching(hasChanged: false)
    private let changed: @Sendable () -> Void

    init(changed: @escaping @Sendable () -> Void) { self.changed = changed }

    deinit { cancel() }

    var isCurrent: Bool {
        lock.withLock { if case .ended = state { false } else { true } }
    }

    /// The provider looks at the front window once more.
    func look() {
        lock.withLock { if case .searching = state { state = .searching(hasChanged: false) } }
    }

    /// False if the use has ended, or if the window has changed since the last look began.
    func begin(with observation: MacCancellation) -> Bool {
        lock.withLock {
            guard case .searching(hasChanged: false) = state else { return false }
            state = .open(observation)
            return true
        }
    }

    func windowHasChanged() {
        let observation = lock.withLock { () -> MacCancellation? in
            switch state {
            case .searching: state = .searching(hasChanged: true)
            case .open(let observation):
                state = .ended
                return observation
            case .ended: break
            }
            return nil
        }
        guard let observation else { return }
        observation.cancel()
        changed()
    }

    /// The mode has closed, or the runtime has waited long enough.
    func cancel() {
        let last = lock.withLock {
            defer { state = .ended }
            return state
        }
        if case .open(let observation) = last { observation.cancel() }
    }
}

/// The front window, while a mode is open in it.
private final class OpenWindow: RuntimeWindow {
    let geometry: OverlayGeometry
    let isReplacement: Bool
    fileprivate let window: FrontWindow
    /// The number that macOS had for the window when the mode opened, if that was certain. Another window can get the
    /// same frame later.
    fileprivate let number: Int?
    /// The numbers of all windows that were on the screen before the search for the front window.
    fileprivate let seen: Set<Int>
    fileprivate let use: WindowUse
    private let provider: MacFrontWindowProvider

    init(
        _ window: FrontWindow, _ geometry: OverlayGeometry, isReplacement: Bool, number: Int?, seen: Set<Int>,
        _ use: WindowUse, _ provider: MacFrontWindowProvider
    ) {
        self.window = window
        self.geometry = geometry
        self.isReplacement = isReplacement
        self.number = number
        self.seen = seen
        self.use = use
        self.provider = provider
    }

    var isCurrent: Bool { use.isCurrent }

    func isOnTop(at point: DesktopPoint) -> Bool { provider.isOnTop(self, at: point) }

    func cancel() { use.cancel() }
}
