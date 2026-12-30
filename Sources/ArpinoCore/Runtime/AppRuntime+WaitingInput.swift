import Foundation

// Fast typing. A key can come before what it is meant for: the window of the next grid is still searched, or a click is
// not done yet after which the mode stays open. Such a key waits here and counts afterwards.

/// What the person has pressed and what does not count yet, in the order in which it came.
struct WaitingInput {
    enum Input: Equatable {
        /// The kernel decides what this event means only when it counts.
        case key(KeyEvent)
        /// A shortcut or a tap that opens a mode.
        case opening(SessionMode)
    }

    struct Entry {
        let number: UInt64
        let input: Input
        fileprivate(set) var place: KeyPlace
        /// Set once the person works in an app again, or another app is in front. The input still counts, but it no
        /// longer clicks or drags.
        fileprivate(set) var overtakenBy: ClosingReason?
    }

    private(set) var entries: [Entry] = []
    private var lastNumber: UInt64 = 0

    var isEmpty: Bool { entries.isEmpty }
    /// A key waits that is meant for the open mode, and not for the next one.
    var beginsWithAKey: Bool { entries.first?.input.event != nil }

    mutating func add(_ input: Input, at place: KeyPlace, comesFirst: Bool = false) {
        lastNumber += 1
        let entry = Entry(number: lastNumber, input: input, place: place)
        entries.insert(entry, at: comesFirst ? 0 : entries.count)
    }

    mutating func remove(_ entry: Entry) { entries.removeAll { $0.number == entry.number } }

    mutating func markOvertaken(by reason: ClosingReason) {
        for index in entries.indices where entries[index].overtakenBy == nil { entries[index].overtakenBy = reason }
    }

    mutating func pointerArrived(at end: DesktopPoint) {
        for index in entries.indices { entries[index].place.pointerArrived(at: end) }
    }

    /// An event of this key waits here.
    func has(_ key: String) -> Bool { entries.contains { $0.input.event?.physicalKey == key } }

    /// The key went down here, and its release has not come yet.
    func holds(_ key: String) -> Bool {
        entries.last { $0.input.event?.physicalKey == key }?.input.event?.phase == .down
    }

    /// The releases of keys that went down before all of this. Their presses have counted already.
    private var olderReleases: [Entry] {
        var pressed: Set<String> = []
        return entries.filter { entry in
            guard let event = entry.input.event else { return false }
            if event.phase == .down { pressed.insert(event.physicalKey) }
            return !pressed.contains(event.physicalKey)
        }
    }

    var firstOlderRelease: Entry? { olderReleases.first }

    func firstPress(of key: String) -> Entry? {
        entries.first { $0.input.event?.physicalKey == key && $0.input.event?.phase == .down }
    }

    /// The press of this key has counted, and its release waits here.
    func owesRelease(of key: String) -> Bool { olderReleases.contains { $0.input.event?.physicalKey == key } }

    /// Forgets what the person has typed. Only these presses stay, with their releases, and every release whose press
    /// has counted. Returns the forgotten key events.
    mutating func removeTyping(except kept: [UInt64]) -> [KeyEvent] {
        var pressStays: [String: Bool] = [:], forgotten: [KeyEvent] = []
        entries = entries.filter { entry in
            guard let event = entry.input.event else { return false }
            if event.phase == .down { pressStays[event.physicalKey] = kept.contains(entry.number) }
            let stays = pressStays[event.physicalKey] ?? true
            if !stays { forgotten.append(event) }
            return stays
        }
        return forgotten
    }

    /// Forgets everything. Returns its key events.
    mutating func removeAll() -> [KeyEvent] {
        defer { entries.removeAll() }
        return entries.compactMap(\.input.event)
    }

    /// Forgets the keys that were meant for a mode that has closed. What opens the next one stays, and so does
    /// everything after it. Returns the forgotten key events.
    mutating func removeKeysBeforeOpening() -> [KeyEvent] {
        let end = entries.firstIndex { $0.input.event == nil } ?? entries.count
        defer { entries.removeFirst(end) }
        return entries[..<end].compactMap(\.input.event)
    }
}

private extension WaitingInput.Input {
    var event: KeyEvent? { if case .key(let event) = self { event } else { nil } }
}

extension AppRuntime {
    // MARK: Waiting

    /// What becomes of a key event that has just come.
    enum KeyTurn {
        case now
        /// It waits, or it does nothing.
        case later
        /// What is open by then has no use for this key.
        case forTheApp
    }

    func turnLocked(of event: KeyEvent, at place: KeyPlace) -> KeyTurn {
        let key = event.physicalKey
        // This key still holds a mouse button, so its release was lost. The kernel lets go of the button at once.
        if event.isFreshPress, safetyKernel.holdsMouseButton(key), !waiting.owesRelease(of: key) { return .now }
        if !event.isFreshPress, waiting.has(key) {
            if !event.isRepeat { waiting.add(.key(event), at: place) }
            return .later
        }
        // A release is missing in the middle of what waits, so nobody knows any more what all of that means.
        if waiting.holds(key) { forgetTypingLocked() }
        // Escape always counts. The kernel also decides about a shortcut at once, and `openingKeyPressedLocked` lets it
        // wait if it must.
        guard let keyMap, event.isFreshPress, key != GridKeys.cancel,
              keyMap.mode(for: .press(event.chord)) == nil else { return .now }
        let next = nextModeLocked, isKeptThen = next.keeps(event, keyMap)
        let lettersNudge = openSession?.lettersNudge == true
        let isKeptNow = openMode.map { keyMap.keeps(event, in: $0, lettersNudge: lettersNudge) } == true
        // If either of the two modes keeps this key, the app in front may not get it by chance.
        guard isKeptThen || isKeptNow else { return .now }
        if !isKeptThen, next.isCertain { return .forTheApp }
        if key == GridKeys.undo, deleteTakesAClickBackLocked, waiting.firstOlderRelease == nil {
            // It comes before what was typed behind the click. But a release that still waits is older than Delete, and
            // it can be the one that clicks.
            if !waiting.isEmpty { forgetTypingLocked(namesStillCount: true) }
            return .now
        }
        if meansAMissingControlLocked(.key(event)) { ignoreNextKeysLocked() }
        if comesTooLateLocked(beginsSearch: next.beginsSearch(with: event, keyMap)) {
            dropLocked([event])
            return .later
        }
        if windowSearch == nil, waiting.isEmpty || openSession.map({ meetsAButtonLocked(event, $0) }) == true,
           openSession.map({ mustWaitLocked(.key(event), for: $0) }) != true { return .now }
        waiting.add(.key(event), at: place)
        return .later
    }

    /// What this key was meant for has just gone. Somebody who types without looking goes on without a pause, so all of
    /// those keys come too late.
    ///
    /// Only the key that begins a search by name always counts, once or twice. Otherwise the letters after it would
    /// choose labels, or click. In the same window, the name means what it did before, so it counts too.
    private func comesTooLateLocked(beginsSearch: Bool) -> Bool {
        guard nowNanoseconds() < oldKeysEnd else { return false }
        if beginsSearch, namesStillCount {
            oldKeysEnd = 0
        } else {
            ignoreNextKeysLocked(namesStillCount: namesStillCount)
        }
        return !beginsSearch
    }

    // MARK: Delete

    /// As long as the key of a click is down, Delete takes the click back, whatever the person has typed since then.
    /// Free Mode has no use for Delete.
    private var deleteTakesAClickBackLocked: Bool {
        openSession.map { $0.freeMode == nil && keyWillClickLocked($0) } == true
    }

    // MARK: A control that is not there

    /// Tab has asked for a control, and there is none. What was meant for it waits already, or it can come in the next
    /// moment. It does nothing, and the keys after it do not either. Otherwise it would take the exact spot. Every
    /// other key goes on in the grid.
    func controlIsMissingLocked(_ session: OpenSession) {
        session.guidance?.missingControlEnd = nowNanoseconds().later(by: WindowSearch.pauseOfTheKeys)
    }

    func meansAMissingControlLocked(_ input: WaitingInput.Input) -> Bool {
        guard let session = openSession, let end = session.guidance?.missingControlEnd, nowNanoseconds() < end
        else { return false }
        return actsOnControl(input, session)
    }

    // MARK: Forgetting

    /// What the person has typed was meant for something that is gone now. The same is true for a shortcut among those
    /// keys, and for everything after it. A search by name that they have begun stays open, but without its text.
    ///
    /// - Parameter namesStillCount: Whether the window is still the same, so that a name means what it did before.
    func forgetTypingLocked(namesStillCount: Bool = false) {
        dropLocked(waiting.removeTyping(except: nextModeLocked.searchKeys))
        ignoreNextKeysLocked(namesStillCount: namesStillCount)
    }

    /// These events never count. The kernel still needs the press of a key whose release waits here.
    private func dropLocked(_ events: [KeyEvent]) {
        safetyKernel.forget(events.filter { !waiting.owesRelease(of: $0.physicalKey) })
    }

    /// Somebody who types without looking goes on for a moment. So a key counts again only after a pause, also in a
    /// mode that a shortcut opens meanwhile. Otherwise Space could click wherever the pointer is.
    func ignoreNextKeysLocked(namesStillCount: Bool = false) {
        let now = nowNanoseconds()
        // Before the pause is over, a name can also be meant for the window that has gone earlier.
        self.namesStillCount = namesStillCount && (self.namesStillCount || now >= oldKeysEnd)
        oldKeysEnd = now.later(by: WindowSearch.pauseOfTheKeys)
    }

    /// Something comes before this input: the control that it acts on, or a click that is not done yet. A key waits for
    /// a click only if it can still mean something after that.
    func mustWaitLocked(_ input: WaitingInput.Input, for session: OpenSession) -> Bool {
        if controlIsAwaitedLocked(session), actsOnControl(input, session) { return true }
        let isAfterAClick = actionComesFirstLocked(session)
        switch input {
        case .opening: return isAfterAClick
        case .key(let event):
            // The runtime hears in the next moment that the window has gone. The key was still meant for it.
            guard session.geometryIsCurrent else { return true }
            return isAfterAClick && !countsAtOnceLocked(event, session)
                && (staysOpenLocked(session) || canBeginSearchLocked(event, session))
        }
    }

    /// The key that begins a search by name. Quick Mode closes with a click, but the app can also refuse that click.
    /// Then the name must not become labels.
    private func canBeginSearchLocked(_ event: KeyEvent, _ session: OpenSession) -> Bool {
        session.quickMode != nil && keyMap?.beginsSearch(event.physicalKey) == true
    }

    /// Whether this input clicks the suggested control, drags it or goes there. The key of Free Mode goes there too,
    /// but as an opening, like the shortcut of Free Mode.
    private func actsOnControl(_ input: WaitingInput.Input, _ session: OpenSession) -> Bool {
        let key: String
        switch input {
        case .opening(let mode): return mode == .free
        case .key(let event):
            guard event.isFreshPress else { return false }
            key = event.physicalKey
        }
        let settings = session.environment.settings
        return switch settings.actionKeys.job(of: key) {
        case .click?, .doubleClick?, .rightClick?, .middleClick?, .confirm?: true
        case .nextAction?, .nextButton?, .nextClickCount?: false
        case nil: key == settings.dragControl?.key || GridKeys.arrows[key] != nil
        }
    }

    /// A scroll key while a button is not done yet closes Free Mode. So it cannot wait behind other keys.
    private func meetsAButtonLocked(_ event: KeyEvent, _ session: OpenSession) -> Bool {
        guard session.freeMode != nil, session.drag != nil,
              case .scroll? = session.environment.settings.freeMode.keys.job(of: event.physicalKey)
        else { return false }
        return true
    }

    var openMode: SessionMode? { openSession?.token.mode ?? windowSearch?.token.mode }

    /// What is open once everything that waits has counted. The mode is nil if the open one closes for certain.
    struct NextMode {
        var mode: SessionMode?
        /// The search by name that is open then. While the person types a name, the key of Free Mode is a letter like
        /// any other.
        var search: QuickModeNameSearch?
        /// The presses in the queue that open this search.
        var searchKeys: [UInt64] = []
        /// W, A, S and D move the target, because a click key stays down.
        var lettersNudge = false
        /// Only as long as nothing waits but what chooses something or opens another mode: a click can fail, and after
        /// the key that begins a drag, the next one means something else.
        var isCertain = true

        /// Whether Arpino keeps this press from the app in front then. A name can need other keys than the mode.
        func keeps(_ event: KeyEvent, _ keyMap: KeyMap) -> Bool {
            guard let mode, !keyMap.passesInEveryMode(event) else { return false }
            return keyMap.keeps(event, in: mode, lettersNudge: lettersNudge)
                || search != nil && QuickModeSearch.belongsToSearch(event.physicalKey, with: event.modifiers)
        }

        /// Whether this key begins a search by name, or a search for the whole name right after that. On some layouts,
        /// the second press of the same key is a letter of the name.
        func beginsSearch(with event: KeyEvent, _ keyMap: KeyMap) -> Bool {
            let key = event.physicalKey
            guard mode == .quick, keyMap.beginsSearch(key) else { return false }
            return search.map { $0.pressing(key, with: event.modifiers)?.isExact == true } ?? true
        }

        /// One more key of a name.
        mutating func type(_ event: KeyEvent, _ entry: UInt64) {
            let key = event.physicalKey, modifiers = event.modifiers
            guard let next = search?.pressing(key, with: modifiers) else {
                if key == GridKeys.undo {
                    (search, searchKeys) = (nil, [])
                } else if !QuickModeSearch.belongsToSearch(key, with: modifiers) {
                    // For example Space. Nobody knows yet whether it will click.
                    isCertain = false
                }
                return
            }
            if next.isExact, search?.isExact == false { searchKeys.append(entry) }
            if !next.isExact, search?.isExact == true { _ = searchKeys.popLast() }
            search = next
        }
    }

    var nextModeLocked: NextMode {
        var next = NextMode(
            mode: openMode, search: openSession?.quickMode?.nameSearch ?? windowSearch?.nameSearch,
            lettersNudge: openSession?.lettersNudge == true)
        // The first two keys of a grid only choose. The third one can click.
        var gridKeyCount = 0
        // A letter that comes before the labels chooses nothing, and the key of Free Mode does nothing after it.
        var labelsAreShown = openSession?.quickMode?.labelsWereVisible == true, labelIsEarly = false
        if let session = openSession {
            if safetyKernel.clickEnds(session.token) {
                next = NextMode()
            } else if freeModeFollowsLocked(session) {
                next.mode = .free
            } else {
                next.isCertain = !actionComesFirstLocked(session) && !controlIsAwaitedLocked(session)
            }
        }
        for entry in waiting.entries {
            switch entry.input {
            case .opening(let mode):
                // Free Mode does not open if a label or a name before it chooses nothing.
                let mayStay = mode == .free && next.mode == .quick && (labelIsEarly || next.search != nil)
                next = NextMode(mode: mode, isCertain: next.isCertain && !mayStay)
                (gridKeyCount, labelsAreShown, labelIsEarly) = (0, false, false)
            case .key(let event) where event.phase == .down && next.mode != nil:
                let key = event.physicalKey, chooses = keyMap?.isChoosingKey(key) == true
                switch next.mode {
                case .quick? where next.search != nil: next.type(event, entry.number)
                case .grid? where key == GridKeys.freeMode, .quick? where key == GridKeys.freeMode && !labelIsEarly:
                    next.mode = .free
                case .quick? where chooses: labelIsEarly = labelIsEarly || !labelsAreShown
                case .quick? where keyMap?.beginsSearch(key) == true:
                    (next.search, next.searchKeys) = (QuickModeNameSearch(), [entry.number])
                case .free? where key == GridKeys.backToGrid: (next.mode, gridKeyCount) = (.grid, 0)
                case .grid? where chooses && gridKeyCount < 2: gridKeyCount += 1
                default: next.isCertain = false
                }
            case .key: break
            }
        }
        return next
    }

    /// The person has asked for a click or a drop, and it is not done yet. Its key can still be down. Or the pointer
    /// still has to go where Free Mode opens, or where an arrow key has sent it.
    func actionComesFirstLocked(_ session: OpenSession) -> Bool {
        guard session.environment.capability.clicksAreOn else {
            // In Continuous Grid, the next spot also begins without a click once the key of this one is up.
            return session.grid.isContinuous && session.clickingKey != nil
        }
        if let drag = session.keyDrag { return drag.dropsNext }
        if let freeMode = session.freeMode {
            // Until its key is up, the press of a button can still become a drag.
            return freeMode.motion?.hasGoal == true || freeMode.motion?.clickAndExit != nil
                || session.drag?.releaseRequested == true
        }
        return clickIsDecidedLocked(session)
    }

    /// Whether the mode stays open after its next click. If Free Mode follows instead, the next keys belong to that.
    private func staysOpenLocked(_ session: OpenSession) -> Bool {
        if freeModeFollowsLocked(session) { return true }
        if session.keyDrag != nil { return false }
        if let quick = session.quickMode { return quick.staysOpenAfterTheClick }
        if let freeMode = session.freeMode { return freeMode.motion?.clickAndExit == nil }
        return session.grid.isContinuous
    }

    /// Some keys belong to the click itself. While its key is down, Delete takes it back, and the keys that nudge move
    /// its spot. If its own key goes down again, the release was hidden, and this press takes the place of the one
    /// before. In Free Mode, a scroll key closes the mode, unless the button comes up at this moment. An arrow key
    /// there only adds its step to the way that the pointer still has to go, but an item must drop first.
    private func countsAtOnceLocked(_ event: KeyEvent, _ session: OpenSession) -> Bool {
        let key = event.physicalKey
        if session.freeMode != nil {
            return switch session.environment.settings.freeMode.keys.job(of: key) {
            case .scroll?: true
            case nil: GridKeys.arrows[key] != nil && session.drag?.releaseRequested != true
            case .move?, .speed?, .button?: false
            }
        }
        guard !clickWaitsLocked(session), session.pendingEffect == nil else { return false }
        return key == GridKeys.undo || key == session.clickingKey?.key || GridKeys.arrows[key] != nil
            || session.lettersNudge && GridKeys.letterNudges[key] != nil
    }

    // MARK: Counting

    /// Everything that waited can count now, one after the other, until something must wait again.
    func performWaitingInput() {
        while let next = lock.withLock({ nextReadyLocked() }) {
            let pointer = next.place.point ?? pointerLocation()
            let followUp = lock.withLock { () -> FollowUp? in
                // Another thread can have been faster, or something can have changed.
                guard let entry = nextReadyLocked(), entry.number == next.number else { return nil }
                if meansAMissingControlLocked(entry.input) {
                    forgetTypingLocked()
                    return nil
                }
                let isFirst = entry.number == waiting.entries.first?.number
                waiting.remove(entry)
                if !isFirst, entry.input.event?.phase == .down { forgetTypingLocked(namesStillCount: true) }
                return performWaitingLocked(entry, at: entry.place.orElse(pointer))
            }
            carryOut(followUp)
        }
    }

    /// The next input that can count now. Before a click is done, or while a window is searched, only the release of an
    /// older key can: the click may need it, and it means nothing to the window. But Delete still takes the click back
    /// if it was pressed before that release.
    private func nextReadyLocked() -> WaitingInput.Entry? {
        guard let first = waiting.entries.first else { return nil }
        let mustWait = openSession.map { mustWaitLocked(first.input, for: $0) } ?? (windowSearch != nil)
        guard mustWait else { return first }
        let release = waiting.firstOlderRelease
        guard deleteTakesAClickBackLocked, let delete = waiting.firstPress(of: GridKeys.undo),
              delete.number < release?.number ?? .max else { return release }
        return delete
    }

    private func performWaitingLocked(_ entry: WaitingInput.Entry, at place: KeyPlace) -> FollowUp? {
        switch entry.input {
        case .opening(let mode):
            return openingKeyPressedLocked(mode, at: place, waitsFirst: true)
        case .key(let event):
            let decision = safetyKernel.observeWaitingInput(event)
            // The app in front can no longer get it.
            if decision.routing == .passThrough {
                safetyKernel.forget([event])
                return nil
            }
            let followUp = performLocked(event, decision, at: place, waitsFirst: true)
            guard let reason = entry.overtakenBy, let session = openSession else { return followUp }
            dropAutomaticMoveLocked(session)
            guard asksForAButtonLocked(session) else { return followUp }
            // The key asks for a click or a drag that nobody wants any more. What it has begun ends with the mode.
            var end = endSessionLocked(reason: reason)
            end.work = followUp?.work ?? []
            return end
        }
    }

    /// The keys so far ask for a mouse button, or they hold one down.
    private func asksForAButtonLocked(_ session: OpenSession) -> Bool {
        keyWillClickLocked(session) || pressWaitsLocked(session) || session.drag != nil || session.keyDrag != nil
    }

    // MARK: Escape

    /// Escape takes back everything that waits, and it closes what is open.
    func cancelWaitingLocked() -> FollowUp? {
        let followUp = openMode == nil ? nil : endSessionLocked()
        safetyKernel.forget(waiting.removeAll())
        return followUp
    }
}
