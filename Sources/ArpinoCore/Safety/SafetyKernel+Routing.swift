import Foundation

// What a key means now, and whether the front app gets it too.
extension SafetyKernel {
    // MARK: Routing

    /// Finds the one route of a key event. The steps run in this order, and the first step that takes the event
    /// decides.
    ///
    /// A repeat and a release go where their press went, so `keyRoutes` comes before the keys of the open mode. The
    /// route of this event is noted there afterwards, whichever step has found it.
    func routeInputLocked(_ event: KeyEvent) -> KeyDecision {
        let key = event.physicalKey
        if event.phase == .down { lastGuidedMoveRelease = nil }

        if passesEveryKey { return .passThrough }
        guard hasPermission() else {
            inputStreamDisconnectedLocked()
            return .passThrough
        }

        if event.phase == .up { return routeKeyUpLocked(event) }
        if let route = keyRoutes[key] { return route == .consume ? routeSecondDownLocked(event) : .passThrough }
        guard started, let map = keyMap else { return .passThrough }
        if !event.isRepeat, !event.isBesideMouseButton, let mode = map.mode(for: .press(event.chord)) {
            return routeOpeningShortcutLocked(mode)
        }
        guard let session = acceptedSession else {
            // A button may still be down after a drag. Then one more Escape tries again to release it.
            if key == GridKeys.cancel { releaseButtonLocked(again: true) }
            return .passThrough
        }
        return routeSessionKeyLocked(event, session, map)
    }

    // MARK: Routing a key-up

    /// A key-up follows its press: to the app in front, or to Arpino. The press alone decided what the release means,
    /// and only the session that took the press may complete it. Every other release only balances its press.
    private func routeKeyUpLocked(_ event: KeyEvent) -> KeyDecision {
        let key = event.physicalKey
        guard keyRoutes.removeValue(forKey: key) == .consume else { return .passThrough }
        guard let session = acceptedSession, wasPressedInSessionLocked(key) else { return .consume() }

        if let press = heldDragPress, press.control.key == key {
            heldDragPress = nil
            return .consume(.dragKeyReleased(press))
        }
        if key == keyMap?.settings.repeatKey, session.mode == .grid, !freeModeInputActive {
            return .consume(.repeatKeyReleased)
        }
        if let press = heldClickKey, press.key == key {
            heldClickKey = nil
            return .consume(.clickKeyReleased(press))
        }
        if heldNudgeKeys.remove(key) != nil { return .consume() }
        if let direction = heldDirectionKeys.removeValue(forKey: key) {
            return .consume(.freeModeDirection(direction, isHeld: false))
        }
        if let direction = heldScrollKeys.removeValue(forKey: key) {
            return .consume(.freeModeScrollDirection(direction, isHeld: false))
        }
        if let button = heldButtonKeys.removeValue(forKey: key) {
            return .consume(.freeModeButton(button, isHeld: false))
        }
        if let speed = heldSpeedKeys.removeValue(forKey: key) {
            return .consume(.freeModeSpeed(speed, isHeld: false))
        }
        if heldChoosingKeys.remove(key) != nil { return routeSelectionKeyUpLocked(key, session) }
        return .consume()
    }

    /// The release of a grid key can move the pointer to a found control, if no other key is held.
    private func routeSelectionKeyUpLocked(_ key: String, _ session: SessionToken) -> KeyDecision {
        let mayMove = session.mode == .grid && noKeyIsHeldLocked(but: key)
        lastGuidedMoveRelease = mayMove ? GuidedMoveRelease(identity: UUID(), session: session) : nil
        return KeyDecision(
            routing: .consume, intent: .selectionKeyRelease(key), guidedMoveRelease: lastGuidedMoveRelease)
    }

    // MARK: Routing a key-down

    /// The shortcut of a mode means the same whatever is open, so it comes before the keys of the open mode. If nothing
    /// may open now, the app in front gets it, and a button that may still be down is released again.
    private func routeOpeningShortcutLocked(_ mode: SessionMode) -> KeyDecision {
        guard acceptedSession != nil || mayOpenLocked() else {
            releaseButtonLocked(again: true)
            return .passThrough
        }
        return .consume(.openMode(mode))
    }

    /// Another down of a key that Arpino already keeps. Only a held nudge key repeats.
    private func routeSecondDownLocked(_ event: KeyEvent) -> KeyDecision {
        guard event.isRepeat, heldNudgeKeys.contains(event.physicalKey) else { return .consume() }
        return .consume(nudgeLocked(for: event) ?? .none)
    }

    /// A key press while a mode is open. The modifiers do not decide what a key of the mode does, except Shift: it
    /// makes the steps of an arrow key ten times as long, and it turns Tab around. A click, a drag and a key of a name
    /// carry them.
    private func routeSessionKeyLocked(_ event: KeyEvent, _ session: SessionToken, _ map: KeyMap) -> KeyDecision {
        let key = event.physicalKey
        // Of the keys of the mode, only Escape still stops the rest of the click.
        if key != GridKeys.cancel, session == sessionOfTheLastClick { return .passThrough }
        if map.passesInEveryMode(event) { return .passThrough }
        // Search text comes before every other meaning, so that a name can contain any letter or digit.
        if quickSearchSession == session, QuickModeSearch.belongsToSearch(key, with: event.modifiers) {
            return event.isRepeat ? .consume() : .consume(.nameKey(key, event.modifiers))
        }
        // While the drag key holds an item, its button is down, so no other key can reach the app in front.
        guard keyDragSession == session || map.keeps(event, in: session.mode, lettersNudge: lettersNudge)
        else { return .passThrough }
        guard !event.isRepeat else { return .consume() }

        if key == GridKeys.cancel {
            forceFailOpenLocked()
            return .consume(.cancel)
        }
        if session.mode == .quick { return routeQuickModeKeyLocked(event, session, map) }
        // While a click key is held, the drag key does nothing, but as one of the letters it can nudge.
        if let control = map.settings.dragControl, key == control.key, nudgeLocked(for: event) == nil {
            return pressDragKeyLocked(event, control, session)
        }
        if keyDragSession == session { return routeKeyDuringKeyDragLocked(event, map) }
        return session.mode == .free ? routeFreeModeKeyLocked(event, map) : routeGridKeyLocked(event, map)
    }

    /// The drag key does nothing while a key is held that clicks.
    private func pressDragKeyLocked(
        _ event: KeyEvent, _ control: DragControl, _ session: SessionToken
    ) -> KeyDecision {
        guard heldClickKey == nil, heldButtonKeys.isEmpty else { return .consume() }
        let press = DragKeyPress(session: session, control: control, modifiers: event.modifiers)
        heldDragPress = press
        return .consume(.dragKeyPressed(press))
    }

    /// While an item is held with the drag key, keys choose the place to drop it.
    private func routeKeyDuringKeyDragLocked(_ event: KeyEvent, _ map: KeyMap) -> KeyDecision {
        let key = event.physicalKey
        if freeModeInputActive {
            if key == GridKeys.backToGrid { return .consume(.returnToGridMode) }
            switch map.settings.freeMode.keys.job(of: key) {
            case .move(let direction)?: return pressDirectionKeyLocked(key, direction)
            case .speed(let speed)?: return pressSpeedKeyLocked(key, speed)
            case .scroll?, .button?: return .consume()
            case nil: return pressNudgeKeyLocked(event) ?? .consume()
            }
        }
        if let nudge = pressNudgeKeyLocked(event) { return nudge }
        if key == GridKeys.freeMode { return .consume(.enterFreeMode) }
        if map.isChoosingKey(key) { return pressChoosingKeyLocked(key) }
        return .consume(key == GridKeys.undo ? .undo : .none)
    }

    private func pressChoosingKeyLocked(_ key: String) -> KeyDecision {
        heldChoosingKeys.insert(key)
        return .consume(.selectionKey(key))
    }

    private func routeQuickModeKeyLocked(
        _ event: KeyEvent, _ session: SessionToken, _ map: KeyMap
    ) -> KeyDecision {
        let key = event.physicalKey
        if key == GridKeys.undo { return .consume(.undo) }
        if key == GridKeys.freeMode { return .consume(.enterFreeMode) }
        // The areas and the key that keeps Quick Mode open mean nothing while a name is typed. The key that begins a
        // search can also be a key of the labels, and then there is no search.
        let isSearching = quickSearchSession == session
        if map.isChoosingKey(key) || key == QuickModeSearch.startKey
            || !isSearching && (key == GridKeys.next || key == GridKeys.continuousGrid) {
            return .consume(.selectionKey(key))
        }
        if isSearching, key == map.settings.actionKeys.confirmInSearch { return routeActionLocked(.confirm, event) }
        return routeActionKeyLocked(event, map)
    }

    /// The action keys mean the same in the grid and in Quick Mode. A key that has none of their jobs does nothing.
    private func routeActionKeyLocked(_ event: KeyEvent, _ map: KeyMap) -> KeyDecision {
        routeActionLocked(map.settings.actionKeys.job(of: event.physicalKey), event)
    }

    private func routeActionLocked(_ command: ActionCommand?, _ event: KeyEvent) -> KeyDecision {
        switch command {
        case nil: return .consume()
        case .nextAction?: return .consume(.cycleAction)
        case .nextButton?: return .consume(.cycleButton)
        case .nextClickCount?: return .consume(.cycleClickCount)
        case let command?:
            // Only one key that clicks can be held at a time.
            guard heldClickKey == nil else { return .consume() }
            let press = ClickKeyPress(
                key: event.physicalKey, selection: command.clickSelection, modifiers: event.modifiers)
            heldClickKey = press
            return .consume(.clickKeyPressed(press))
        }
    }

    private func routeFreeModeKeyLocked(_ event: KeyEvent, _ map: KeyMap) -> KeyDecision {
        let key = event.physicalKey
        if key == GridKeys.backToGrid { return .consume(.returnToGridMode) }
        if key == map.settings.clickAndExitKey {
            // It does nothing beside a held button key or scroll key. Movement keys do not matter: the pointer may
            // still move until this key comes up and clicks.
            guard heldButtonKeys.isEmpty, heldScrollKeys.isEmpty else { return .consume() }
            heldButtonKeys[key] = .primary
            return .consume(.freeModeButton(.primary, isHeld: true))
        }
        switch map.settings.freeMode.keys.job(of: key) {
        case .button(let button)?:
            // Only one button at a time. If the first key is up again, only its click is not done yet. Then the runtime
            // keeps the second one for the next click.
            guard heldButtonKeys.isEmpty else { return .consume() }
            heldButtonKeys[key] = button
            return .consume(.freeModeButton(button, isHeld: true))
        case .speed(let speed)?: return pressSpeedKeyLocked(key, speed)
        case .move(let direction)?: return pressDirectionKeyLocked(key, direction)
        case .scroll(let direction)?:
            // Scroll keys do nothing while a mouse-button key holds an item, so nothing scrolls and nothing clashes.
            // They work again when they are pressed after the drag.
            guard !freeModeButtonDownIsConfirmedLocked() else { return .consume() }
            heldScrollKeys[key] = direction
            return .consume(.freeModeScrollDirection(direction, isHeld: true))
        case nil: return pressNudgeKeyLocked(event) ?? .consume()
        }
    }

    private func pressDirectionKeyLocked(_ key: String, _ direction: Direction) -> KeyDecision {
        heldDirectionKeys[key] = direction
        return .consume(.freeModeDirection(direction, isHeld: true))
    }

    private func pressSpeedKeyLocked(_ key: String, _ speed: FreeModeSpeedModifier) -> KeyDecision {
        heldSpeedKeys[key] = speed
        return .consume(.freeModeSpeed(speed, isHeld: true))
    }

    /// Each arrow key nudges, and each of W, A, S and D while a click key has been held for some time. Shift makes ten
    /// steps of one.
    private func nudgeLocked(for event: KeyEvent) -> KeyIntent? {
        let letters = lettersNudge ? GridKeys.letterNudges : [:]
        return (GridKeys.arrows[event.physicalKey] ?? letters[event.physicalKey]).map {
            .nudge($0, steps: event.modifiers.contains(.shift) ? 10 : 1)
        }
    }

    /// Nil if this key does not nudge now.
    private func pressNudgeKeyLocked(_ event: KeyEvent) -> KeyDecision? {
        guard let nudge = nudgeLocked(for: event) else { return nil }
        heldNudgeKeys.insert(event.physicalKey)
        return .consume(nudge)
    }

    private func routeGridKeyLocked(_ event: KeyEvent, _ map: KeyMap) -> KeyDecision {
        let key = event.physicalKey
        if let nudge = pressNudgeKeyLocked(event) { return nudge }
        if key == GridKeys.next {
            return .consume(.cycleGuidedCandidate(reverse: event.modifiers.contains(.shift)))
        }
        if key == map.settings.repeatKey { return .consume(.repeatKeyPressed) }
        if let direction = GridKeys.displays[key] { return .consume(.displayCycle(direction)) }
        if map.isChoosingKey(key) { return pressChoosingKeyLocked(key) }
        return switch key {
        case GridKeys.undo: .consume(.undo)
        case GridKeys.continuousGrid: .consume(.toggleContinuousGrid)
        case GridKeys.freeMode: .consume(.enterFreeMode)
        case GridKeys.findControl: .consume(.assistQuery)
        default: routeActionKeyLocked(event, map)
        }
    }
}
