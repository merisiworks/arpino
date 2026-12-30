import Foundation

// The drag key: choose an item, pick it up, choose where it goes, drop it. The keys of the grid or of Free Mode do the
// choosing.
extension AppRuntime {
    // MARK: Keys

    /// While the drag key drags, every key belongs to the drag.
    func performInDragLocked(_ intent: KeyIntent, _ session: OpenSession, _ drag: KeyDrag) -> FollowUp? {
        switch intent {
        case .dragKeyReleased(let press): return dragKeyReleasedLocked(press, session, drag)
        case .selectionKey(let key): return chooseInDragLocked(key, session, drag)
        case .undo: return chooseInDragLocked(nil, session, drag)
        case .nudge(let direction, let steps): return nudgeInDragLocked(direction, steps: steps, session, drag)
        case .selectionKeyRelease(let key):
            guard drag.openChoice == key else { return nil }
            takeChosenPointLocked(session, drag)
            return nextStepLocked()
        case .enterFreeMode: return steerInDragLocked(true, session, drag)
        case .returnToGridMode: return steerInDragLocked(false, session, drag)
        default: return nil
        }
    }

    /// `pointer` is where the item is in Free Mode.
    func dragKeyPressedLocked(
        _ press: DragKeyPress, _ session: OpenSession, pointer: DesktopPoint?
    ) -> FollowUp {
        var followUp = takeDragKeyLocked(press, session, pointer: pointer) ?? .wait
        followUp.work.append { [self] in armHeldKeyCheck(for: session.token) }
        return followUp
    }

    private func takeDragKeyLocked(
        _ press: DragKeyPress, _ session: OpenSession, pointer: DesktopPoint?
    ) -> FollowUp? {
        let chosen = chosenPlaceLocked(session)
        if session.keyDrag == nil {
            guard dragCanBeginLocked(session) else { return nil }
            // The mode must not stay open without the drag, because the next letters would click.
            guard safetyKernel.prepareKeyDrag(press) else { return cancelSessionLocked() }
            beginDragLocked(press.control, session, pointer: pointer)
        }
        guard let drag = session.keyDrag, drag.choice != nil else { return nil }
        if drag.phase == .choosingItem, let chosen {
            session.grid.take()
            takeItemLocked(at: chosen, drag)
        }
        takeChosenPointLocked(session, drag)
        switch drag.phase {
        case .itemChosen:
            drag.choiceIsTaken = true
            drag.needsFrame = true
            drag.modifiers = press.modifiers
            if drag.mustStayDown {
                drag.holdPress = press
                return pickUpLocked(session, drag)
            }
            drag.tap = .pickUp
        case .movingToItem, .pickingUp, .goingBack, .holding, .movingItem:
            drag.tap = .drop
            drag.needsFrame = true
            session.freeMode?.motion?.keysChanged()
        case .choosingItem, .dropping:
            break
        }
        return nextStepLocked()
    }

    private func dragKeyReleasedLocked(
        _ press: DragKeyPress, _ session: OpenSession, _ drag: KeyDrag
    ) -> FollowUp? {
        if drag.holdPress == press {
            takeChosenPointLocked(session, drag)
            takeChosenPartLocked(session, drag)
            // Before the item is held, there is nothing to drop. But if the person has already chosen where it goes, it
            // goes there.
            guard drag.hasPickedUp || !drag.destinations.isEmpty else { return cancelSessionLocked() }
            drag.holdPress = nil
        } else {
            guard let tap = drag.tap else { return nil }
            drag.tap = nil
            if tap == .pickUp { return pickUpLocked(session, drag) }
            takeChosenPartLocked(session, drag)
        }
        drag.dropsNext = true
        return nextStepLocked()
    }

    // MARK: Beginning

    private func dragCanBeginLocked(_ session: OpenSession) -> Bool {
        guard session.environment.capability.clicksAreOn, session.drag == nil else { return false }
        // A click that the person has asked for comes first, even if it still waits for the overlay.
        if let freeMode = session.freeMode { return freeMode.motion?.clickWaits != true }
        return session.pendingEffect == nil && !clickWaitsLocked(session)
    }

    /// The drag key takes over. In Free Mode, the item is where the pointer is. In the grid, it is where a click key
    /// would click. If nothing is chosen there yet, the person does that next.
    private func beginDragLocked(_ control: DragControl, _ session: OpenSession, pointer: DesktopPoint?) {
        let drag = KeyDrag(
            control: control,
            offersFreeMode: session.window == nil && session.environment.capability.clicksAreOn)
        if let freeMode = session.freeMode {
            freeMode.origin = nil
            drag.item = pointer
            drag.phase = .itemChosen
            drag.chosen = freeMode.takeChosen()
            freeMode.limit = .unlimited
            freeMode.motion?.keysChanged()
            freeMode.motion?.steps.resetMove()
            // Nothing may scroll away what the drag picks up.
            freeMode.motion?.owedLines.removeAll()
        } else if let control = session.guidance?.marked {
            drag.chosen = ChosenTarget(control.target, targetLocked(control, session))
        }
        // Whatever the keys had begun in the grid ends here. Only the choice stays.
        session.grid.endContinuousGrid()
        retireGuidanceLocked(session)
        session.clickingKey = nil
        session.letterNudgeHold = nil
        session.lastClick = nil
        drag.needsFrame = true
        session.keyDrag = drag
    }

    // MARK: Choosing

    /// A grid key, or nil for Delete.
    private func chooseInDragLocked(_ key: String?, _ session: OpenSession, _ drag: KeyDrag) -> FollowUp? {
        guard let choice = drag.choice else { return nil }
        let event = key.map(GridEvent.selectionKey) ?? .undo
        if choice == .destination {
            if key != nil { takeChosenPointLocked(session, drag) }
            if drag.choiceIsTaken {
                // So far, nothing new is chosen that Delete could take back.
                guard key != nil else { return nil }
                session.grid.startOver()
                drag.choiceIsTaken = false
            }
        }
        guard session.grid.handle(event).accepted else { return nil }
        drag.openChoice = session.grid.isFinal ? key : nil
        if choice == .item { drag.phase = .choosingItem }
        drag.needsFrame = true
        return nextStepLocked()
    }

    /// The chosen point is the item, or the next place where the item goes. It counts as soon as its letter comes up or
    /// the next key goes down. So the keys of a fast typist can overlap.
    private func takeChosenPointLocked(_ session: OpenSession, _ drag: KeyDrag) {
        guard drag.openChoice != nil, let point = chosenPlaceLocked(session) else { return }
        if drag.phase == .choosingItem { return takeItemLocked(at: point, drag) }
        drag.openChoice = nil
        drag.destinations.append(.place(point))
        drag.choiceIsTaken = true
        drag.needsFrame = true
    }

    /// The item drops now. If the person has chosen only a row or a cell for that, its center is meant.
    private func takeChosenPartLocked(_ session: OpenSession, _ drag: KeyDrag) {
        guard !drag.choiceIsTaken, let region = session.grid.snapshot.selectedRegion else { return }
        drag.destinations.append(.place(session.geometry.desktopPoint(at: region.center)))
    }

    private func takeItemLocked(at point: DesktopPoint, _ drag: KeyDrag) {
        drag.openChoice = nil
        drag.item = point
        drag.phase = .itemChosen
        drag.needsFrame = true
    }

    /// An arrow key moves the spot of the item in small steps, and once the item is picked up, the item itself.
    private func nudgeInDragLocked(
        _ direction: Direction, steps: Int, _ session: OpenSession, _ drag: KeyDrag
    ) -> FollowUp? {
        guard let choice = drag.choice else { return nil }
        let points = session.environment.settings.nudge.points(in: steps)
        if choice == .item {
            session.grid.nudge(direction, by: points, in: session.geometry)
            if let spot = chosenPlaceLocked(session) { takeItemLocked(at: spot, drag) }
            return nextStepLocked()
        }
        takeChosenPointLocked(session, drag)
        let chosen = drag.choiceIsTaken ? nil : chosenPlaceLocked(session)
        let step = ArrowStep(direction: direction, points: points)
        if chosen == nil, case .steps(let before) = drag.destinations.last {
            drag.destinations[drag.destinations.count - 1] = .steps(before + [step])
        } else if chosen == nil, drag.destinations.isEmpty, heldKeysMoveNowLocked(session) {
            drag.destinations.append(.steps([step]))
        } else {
            guard let start = chosen ?? drag.lastPlace(after: session.drag?.step) else { return nil }
            // Only the last place moves. If the item has not set out for it yet, it goes to the new one at once. So it
            // never falls behind a held arrow key.
            if chosen == nil { _ = drag.destinations.popLast() }
            drag.destinations.append(.place(session.geometry.targetFrame.point(after: [step], from: start)))
        }
        session.grid.startOver()
        drag.choiceIsTaken = false
        drag.needsFrame = true
        return nextStepLocked()
    }

    /// While the item is held, the person can change between the keys of the grid and those of Free Mode. The next key
    /// has its new meaning at once, even if the item is still on its way.
    private func steerInDragLocked(
        _ isSteering: Bool, _ session: OpenSession, _ drag: KeyDrag
    ) -> FollowUp? {
        guard drag.choice == .destination, drag.offersFreeMode else { return nil }
        guard safetyKernel.setKeyDragSteering(free: isSteering, session: session.token)
        else { return cancelSessionLocked() }
        takeChosenPointLocked(session, drag)
        session.freeMode?.stopTimers()
        session.freeMode = isSteering
            ? RuntimeFreeMode(motion: makeFreeModeMotion(in: session.environment), limit: .unlimited) : nil
        session.grid.startOver()
        drag.choiceIsTaken = false
        drag.needsFrame = true
        return nextStepLocked()
    }

    // MARK: Moving

    /// Closes the mode if the item is not on this display, because the person can have taken the pointer to another one
    /// with the mouse. Closes it also if the item has no room around it for the small moves of a pickup.
    private func pickUpLocked(_ session: OpenSession, _ drag: KeyDrag) -> FollowUp? {
        guard let item = drag.item else { return cancelSessionLocked() }
        guard session.geometry.display.frame.contains(item)
        else { return cancelSessionLocked(reason: .pointerOnOtherDisplay) }
        guard let path = DragPath.pickup(from: item, in: session.geometry.targetFrame)
        else { return cancelSessionLocked() }
        drag.path = path
        drag.lastPoint = item
        drag.phase = .movingToItem
        drag.needsFrame = true
        return nextStepLocked()
    }

    /// The item is held, and nothing is on its way. It goes to the next destination or drops. If the person has not
    /// chosen what comes next, the grid is free for that.
    private func followChoiceLocked(_ session: OpenSession, _ drag: KeyDrag) {
        if !drag.destinations.isEmpty, let start = drag.lastPoint {
            let place = switch drag.destinations.removeFirst() {
            case .place(let point): point
            case .steps(let steps): session.geometry.targetFrame.point(after: steps, from: start)
            }
            drag.path = DragPath.arrival(at: place, from: start)
            drag.phase = .movingItem
        } else if drag.dropsNext {
            // It drops at its place, so it goes back there first.
            if drag.phase == .goingBack { return }
            drag.phase = .dropping
        } else if drag.choiceIsTaken {
            session.grid.startOver()
            drag.choiceIsTaken = false
        } else {
            return
        }
        drag.needsFrame = true
    }

    /// The next step of the drag key's drag. Nil while the keys of Free Mode move the item.
    func dragKeyStepLocked(_ session: OpenSession) -> FollowUp? {
        guard let drag = session.keyDrag else { return nil }
        guard session.geometryIsCurrent else { return cancelSessionLocked() }
        // The end of a step goes on from here.
        guard session.pendingEffect == nil, session.drag?.step == nil else { return .wait }
        if drag.phase == .goingBack || drag.phase == .holding { followChoiceLocked(session, drag) }
        if drag.needsFrame { return nextFrameLocked(session) }
        guard pointerWork == nil, frameIsVisibleLocked else { return .wait }
        let operation: PointerDragOperation
        switch drag.phase {
        case .choosingItem, .itemChosen:
            return .wait
        case .holding:
            return session.freeMode != nil && drag.tap == nil ? nil : .wait
        case .movingToItem:
            guard let item = drag.item else { return cancelSessionLocked() }
            guard case .held(let heldInput) = nameKeysLocked(
                session, owner: drag.holdPress.map { .dragKey($0, mayBeUp: true) }) else { return .wait }
            return sendLocked(
                .moveOnly(target: item), then: .continueDragPickup, in: session, on: drag.chosen?.target,
                heldInput: heldInput)
        case .pickingUp where session.drag?.owner == nil:
            session.drag = ButtonDrag(.primary, modifiers: drag.modifiers, chosen: drag.chosen)
            operation = .begin(button: .primary, modifiers: drag.modifiers)
        case .goingBack where !drag.pauseIsOver && !drag.dropsNext:
            return .wait
        case .pickingUp, .goingBack, .movingItem:
            guard let owner = session.drag?.owner, let point = drag.path.first else { return cancelSessionLocked() }
            operation = .move(owner: owner, target: point)
        case .dropping:
            guard let owner = session.drag?.owner else { return cancelSessionLocked() }
            operation = .release(owner: owner)
        }
        // If the drag key has just been let go, its release decides what follows.
        return sendDragStepLocked(operation, in: session) ?? .wait
    }

    /// The pointer is at the item, and the button goes down next. If the drag key was read as up, the pickup waits for
    /// its release.
    func movedToItemLocked(_ session: OpenSession, _ answer: PointerEffectAcknowledgement) -> FollowUp? {
        guard let drag = session.keyDrag else { return cancelSessionLocked() }
        if answer.outcome == .withheld { return nextStepLocked() }
        guard answer.outcome == .committed
        else { return cancelSessionLocked(reason: answer.closingReason) }
        drag.phase = .pickingUp
        return nextFrameLocked(session)
    }

    func dragKeyStepEndedLocked(
        _ session: OpenSession, _ drag: KeyDrag, _ button: ButtonDrag, _ step: DragStep,
        _ answer: PointerDragAcknowledgement
    ) -> FollowUp? {
        switch answer.outcome {
        case .withheld:
            // A key has come up that the step depends on. The item goes on from where it is.
            break
        case .held(let owner):
            button.owner = owner
            (button.chosen, drag.chosen) = (nil, nil)
        case .moved:
            drag.lastPoint = step.point
            return movedInDragLocked(session, drag)
        case .released:
            return endSessionLocked(afterAction: true)
        case .rejected, .failedAndCleaned, .cleanupUncertain:
            return dragHasFailedLocked(session, step, answer)
        }
        return nextStepLocked()
    }

    private func movedInDragLocked(_ session: OpenSession, _ drag: KeyDrag) -> FollowUp? {
        if drag.phase == .holding {
            session.freeMode?.motion?.steps.confirmMove()
            return nextStepLocked()
        }
        drag.path.removeFirst()
        guard drag.path.isEmpty else {
            // The small moves of a pickup do not wait for the overlay.
            if drag.phase == .movingItem { drag.needsFrame = true }
            return nextStepLocked()
        }
        drag.needsFrame = true
        if drag.phase == .pickingUp, let item = drag.item { return goBackLocked(to: item, session, drag) }
        // The item is where it should be for now.
        matchFreeModeToHeldKeysLocked(session)
        drag.phase = .holding
        return nextStepLocked()
    }

    /// The small moves have taken the item a little away from its place. It goes back, so the drag begins exactly
    /// there, and nothing changes if the person lets go. An app that gets several moves at once sees only the last one,
    /// so without the pause it would not notice that the pointer has moved.
    private func goBackLocked(to place: DesktopPoint, _ session: OpenSession, _ drag: KeyDrag) -> FollowUp {
        drag.path = [place]
        drag.phase = .goingBack
        let token = session.token
        var followUp = nextStepLocked() ?? .wait
        followUp.work.append { [self] in
            timers.steps.schedule(afterNanoseconds: KeyDrag.pauseNanoseconds) { [weak self] in
                guard let self else { return }
                change {
                    guard openSession?.token == token, let drag = openSession?.keyDrag else { return nil }
                    drag.pauseIsOver = true
                    return nextStepLocked()
                }
            }
        }
        return followUp
    }
}
