import ApplicationServices
import ArpinoCore
import Dispatch

/// Finds the controls of the app in front, and keeps them until the next search. Quick Mode and guided selection have
/// one of these each.
///
/// A search asks the app many questions and waits for each answer. So it runs on a queue of its own, and the main
/// thread goes on. Meanwhile the person can end the mode or start another search. So the runtime numbers its searches,
/// and a later one has a higher number. Only the last one counts.
///
/// A page that moves takes its controls along. So a search begins when the page in front is still.
final class ControlSearcher: @unchecked Sendable {
    /// The controls that a search gives out.
    struct Answer: Sendable {
        let windowFrame: DesktopRect
        /// The number of the search and the place in this list make the token of each control.
        let controls: [TargetCandidate]
        let names: [TargetCandidateToken: String]
        /// See `FoundControl.outer`.
        let outerNames: [TargetCandidateToken: [String]]
        let hasAllNames: Bool
        let isComplete: Bool
        let hasCoveredControl: Bool
        let isUncovered: Bool
    }

    let reads: any AccessibilityReading
    let now: @Sendable () -> UInt64
    /// Both let this many nanoseconds pass. `pause` holds its thread, so nobody calls it on the main thread.
    private let pause: @Sendable (UInt64) -> Void
    let sleep: @Sendable (UInt64) async -> Void
    private let asksChromiumApps: @MainActor () -> Bool
    /// The windows of Arpino itself. The answer may take this many nanoseconds, and nil says that there was none.
    private let ownWindows: @Sendable (_ nanoseconds: UInt64) -> [DesktopRect]?
    private let pageMotion: PageMotion

    private let queue = DispatchQueue(label: "works.merisi.arpino.controls", qos: .userInitiated)
    /// For so long after a search has waited for a web page in vain, the next ones in this app do not wait.
    private static let pauseOfTheWait: UInt64 = 60_000_000_000
    /// The apps in which a search has waited in vain, when that was, and whether it could ask the app for the page.
    /// Only the queue uses this.
    private var missingPages: [pid_t: (time: UInt64, couldAsk: Bool)] = [:]

    private let lock = NSLock()
    private var latest: UInt64 = 0
    private var endedThrough: UInt64 = 0
    /// What the last search has found, with its number and the revision of the page motion when it began to read.
    private var memory: (number: UInt64, found: FoundControls, page: UInt64)?

    init(
        pageMotion: PageMotion, reads: any AccessibilityReading = LiveAccessibilityReads(),
        asksChromiumApps: @escaping @MainActor () -> Bool,
        ownWindows: @escaping @Sendable (UInt64) -> [DesktopRect]? = OwnWindows.frames(within:),
        now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        pause: @escaping @Sendable (UInt64) -> Void = { usleep(UInt32($0 / 1_000)) },
        sleep: @escaping @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }
    ) {
        self.pageMotion = pageMotion
        self.reads = reads
        self.asksChromiumApps = asksChromiumApps
        self.ownWindows = ownWindows
        self.now = now
        self.pause = pause
        self.sleep = sleep
    }

    // MARK: Which search counts

    /// Ends the search before. False if this search has ended already, or if a later one has begun.
    func begin(_ number: UInt64) -> Bool {
        lock.withLock {
            guard number > endedThrough, number >= latest else { return false }
            latest = number
            memory = nil
            return true
        }
    }

    func isCurrent(_ number: UInt64) -> Bool { lock.withLock { isCurrentLocked(number) } }

    /// The runtime can end a search at any time, also before it has begun. This only takes a lock, because the runtime
    /// holds its own meanwhile.
    func end(_ number: UInt64) {
        lock.withLock {
            endedThrough = max(endedThrough, number)
            if latest <= endedThrough { memory = nil }
        }
    }

    private func isCurrentLocked(_ number: UInt64) -> Bool { number == latest && number > endedThrough }

    // MARK: The search

    @MainActor
    func search(_ number: UInt64, for goal: SearchGoal) async throws(SearchFailure) -> Answer {
        await waitForStillPage(number)
        guard isCurrent(number) else { throw .cancelled }
        let asksChromiumApps = asksChromiumApps(), ownWindows = ownWindows(ControlSearch.longestSearch) ?? []
        return try await queue.run { [self] in
            // The search before this one can have waited for an answer until now. So the time begins here.
            let questions = questions(number, until: now() + ControlSearch.longestSearch, ownWindows)
            let search = ControlSearch(for: goal, questions, asksChromiumApps: asksChromiumApps)
            return Result { () throws(SearchFailure) in try run(search, number) }
        }.get()
    }

    /// A page that does not come to rest is read as it is after two seconds.
    @MainActor
    private func waitForStillPage(_ number: UInt64) async {
        let start = now()
        while isCurrent(number), let rest = pageMotion.rest(keysWrite: false) {
            // Somebody who writes need not wait.
            if pageMotion.rest(keysWrite: true) == nil, await textHasFocus(number) { return }
            let waited = now() &- start
            guard waited < PageMotion.longestWait else { return }
            await sleep(min(rest, PageMotion.longestWait - waited))
        }
    }

    @MainActor
    private func textHasFocus(_ number: UInt64) async -> Bool {
        // After this time, the page is still anyway.
        let questions = questions(number, until: now() + PageMotion.pause)
        return await queue.run { questions.textHasFocus() }
    }

    private func run(_ search: ControlSearch, _ number: UInt64) throws(SearchFailure) -> Answer {
        let start = now(), page = pageMotion.revision
        missingPages = missingPages.filter {
            start - $1.time < Self.pauseOfTheWait && $1.couldAsk == search.asksChromiumApps
        }
        let (found, missesPage) = try search.run(waitsForPage: { [missingPages] in missingPages[$0] == nil })
        let process = found.window.process
        missingPages[process] = missesPage ? missingPages[process] ?? (start, search.asksChromiumApps) : nil
        lock.withLock { if isCurrentLocked(number) { memory = (number, found, page) } }
        let controls = found.controls.enumerated().map { ordinal, control in
            (TargetCandidateToken(requestGeneration: number, ordinal: UInt32(ordinal)), control)
        }
        return Answer(
            windowFrame: found.window.frame,
            controls: controls.map { token, control in
                TargetCandidate(token: token, role: control.kind, frame: control.visibleFrame,
                                point: control.points[0], labelEnd: control.labelEnd)
            },
            names: Dictionary(uniqueKeysWithValues: controls.compactMap { token, control in
                control.name.map { (token, $0) }
            }),
            outerNames: Dictionary(uniqueKeysWithValues: controls.map { token, control in
                (token, control.outer.compactMap(\.name))
            }),
            hasAllNames: found.hasAllNames, isComplete: found.isComplete, hasCoveredControl: found.hasCoveredControl,
            isUncovered: found.isUncovered)
    }

    private func questions(_ number: UInt64, until end: UInt64, _ ownWindows: [DesktopRect] = []) -> AppQuestions {
        AppQuestions(reads: reads, now: now, pause: pause, isWanted: { [weak self] in self?.isCurrent(number) == true },
                     end: end, ownWindows: ownWindows)
    }

    // MARK: The last look

    /// The questions about a control of the last search, for the moment when the pointer acts on it.
    func checks(for token: TargetCandidateToken) -> TargetChecks {
        guard let (number, found, page) = lock.withLock({ memory }), number == token.requestGeneration,
              found.controls.indices.contains(Int(token.ordinal))
        else { return TargetChecks(look: { _, _ in .hasChanged }) }
        let look = ControlLook(
            at: found.controls[Int(token.ordinal)], in: found, pageMotion: pageMotion, since: page, now: now,
            questions: questionsForALook)
        return TargetChecks(look: { look.look($0, at: $1) }, isCurrent: { look.isCurrent })
    }

    /// The time begins now. Nil if the main thread is busy all this time.
    @Sendable
    private func questionsForALook() -> AppQuestions? {
        let end = now() + ControlLook.longestLook
        guard let ownWindows = ownWindows(ControlLook.longestLook) else { return nil }
        // Without every answer the pointer does nothing. So each question can take all the time that is left.
        return AppQuestions(
            reads: reads, now: now, pause: pause, isWanted: { true }, end: end, longestWait: .max,
            ownWindows: ownWindows)
    }
}

extension DispatchQueue {
    /// Runs work that waits for other apps. The tasks of Swift share a few threads. Work that waits must not hold one
    /// of them, so it needs a queue.
    func run<Answer: Sendable>(_ work: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            async { continuation.resume(returning: work()) }
        }
    }
}
