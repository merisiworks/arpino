import Foundation

// Quick Mode: clicking the control whose label is typed, or opening the grid if there are no labels.
extension AppRuntime {
    // MARK: The key

    /// The confirm key or a click key goes down. Its release clicks the chosen control. If there are no labels, the
    /// confirm key opens the grid instead, as the status says.
    func quickClickKeyPressedLocked(_ click: ClickKeyPress, _ session: OpenSession) -> FollowUp? {
        guard let quick = session.quickMode, quick.clickingKey == nil, session.pendingEffect == nil,
              session.geometryIsCurrent else { return nil }
        guard let typing = quick.typing else {
            guard quick.reasonWithoutLabels != nil, !quick.isSearching, click.selection == nil, frameIsVisibleLocked,
                  session.geometry.targetFrame.hasRoomForGrid else { return nil }
            return openLocked(.grid, scope: .window, at: nil)
        }
        // A label counts as soon as it is typed. But the person must have seen what a search by name has found.
        guard session.environment.capability.clicksAreOn, quick.labelsWereVisible,
              !quick.isSearching || frameIsVisibleLocked, typing.selectedHint != nil else { return nil }
        quick.clickingKey = ClickingKey(
            key: click.key, action: (click.selection ?? quick.selection).action, modifiers: click.modifiers)
        return nil
    }

    func quickClickKeyReleasedLocked(_ click: ClickKeyPress, _ session: OpenSession) -> FollowUp? {
        guard let quick = session.quickMode, quick.clickingKey?.key == click.key,
              quick.clickingKey?.isReleased == false else { return nil }
        quick.clickingKey?.isReleased = true
        return labelIsChosenLocked(quick, session)
    }

    /// The key is up that acts on the chosen control. Nil if that has to wait until the overlay shows what is chosen.
    func labelIsChosenLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> FollowUp? {
        guard let typing = quick.typing, let hint = typing.selectedHint else {
            // It was found by its name, and a password field has got the keyboard since the press of the key.
            return cancelSessionLocked()
        }
        quick.searchOfTheClick = typing.search
        quick.typing = typing.selectingByLabel(hint)
        return nextStepLocked()
    }

    // MARK: The click

    /// The pointer goes to the control and does what was asked for there. Nil if there is nothing to do, or until the
    /// overlay shows what is chosen.
    func actOnLabelLocked(_ session: OpenSession) -> FollowUp? {
        guard canActLocked(session), let quick = session.quickMode, let key = quick.clickingKey, key.isReleased,
              let hint = quick.typing?.selectedHint else { return nil }
        return sendLocked(
            PointerEffectPlan(key.action, at: hint.advisoryActionPoint),
            then: key.opensFreeMode ? .openFreeMode
                : quick.staysOpenAfterTheClick ? .continueQuickSession : .endSession,
            in: session, modifiers: key.modifiers,
            on: OutputTarget(window: session.window, control: quickModeProvider?.checks(for: hint)))
    }

    /// The checkbox was clicked, and the labels wait for the next one. Nil if Quick Mode must close instead.
    func nextLabelLocked(_ session: OpenSession) -> FollowUp? {
        guard let quick = session.quickMode, quick.isContinuous, let typing = quick.typing, session.geometryIsCurrent,
              frameIsVisibleLocked, !safetyKernel.typingIsProtected() else { return nil }
        quick.clickingKey = nil
        if quick.pageHasMoved { return findControlsAgainLocked(quick, session) }
        quick.typing = typing.readyForNextLabel()
        quick.status = quickStatusLocked(quick, session)
        return nextFrameLocked(session)
    }
}
