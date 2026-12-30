/// What the runtime asks of the kernel. The app has one kernel, `SafetyKernel`; tests also use scripted ones.
///
/// The runtime may call the kernel while it holds its own lock. The kernel calls back only from its own queues, and
/// never under its lock. So the order of the two locks is always the same.
protocol SafetyKernelControlling: RuntimeHeartbeatChecking {
    // MARK: Start and stop

    func start()
    func prepareForShutdown(completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void)
    /// The keys of the settings. Nil while Arpino does not listen: every key then goes to the app in front.
    func setKeyMap(_ map: KeyMap?)
    /// While this is on, every key goes to the front app and nothing opens.
    func setPassesEveryKey(_ passes: Bool)
    func inputStreamDisconnected()

    // MARK: Fail open

    /// Ends the session, passes keys through again and releases the button that the kernel holds. For each press, it
    /// tries that at most three times.
    func forceFailOpen()
    /// Something new has happened. So the kernel tries again to release a button that may still be down.
    func retryRelease()

    // MARK: The heartbeat of the runtime

    @discardableResult
    func renewRuntimeHeartbeat() -> Bool
    @discardableResult
    func recoverRuntimeHeartbeatAfterExplicitRestart() -> Bool
    /// True once for each trip, for the one that reports it.
    @discardableResult
    func claimRuntimeHeartbeatWatchdogTrip() -> Bool

    // MARK: Keys

    /// Decides what this event means and who gets it.
    func observeInput(_ event: KeyEvent) -> KeyDecision
    /// Only says who gets this event, because it waits, or because it means nothing. Arpino keeps a press. A repeat and
    /// a release go where their press went.
    func route(_ event: KeyEvent) -> KeyRouting
    /// Decides what an event means that has waited. By now, the key can be down again, and the app in front can have
    /// that press. So nothing changes about who gets the key.
    func observeWaitingInput(_ event: KeyEvent) -> KeyDecision
    /// These events never count. What an earlier press of their keys meant is over too, because each key has gone up or
    /// down since then.
    func forget(_ events: [KeyEvent])
    /// What is open next has no use for this press, although the open mode has. So the app in front gets the key.
    func letPass(_ event: KeyEvent) -> KeyDecision
    /// Whether the click that closes this mode has put its button down. Then the person already types into the app in
    /// front, also if the end of the click takes longer.
    func clickEnds(_ session: SessionToken) -> Bool
    /// The press of this key holds a mouse button down, or will.
    func holdsMouseButton(_ key: String) -> Bool

    // MARK: Passwords

    /// Whether macOS protects typing now, for example because a password field has the keyboard. No mode may be open
    /// then, and nobody may use the name of a control.
    func typingIsProtected() -> Bool

    // MARK: A session

    /// Ends what is open and opens this mode in its place. The next key already belongs to it. An effect for other
    /// displays, settings or permissions than those of the lease is refused later.
    ///
    /// Nil if nothing may open now. If a button may still be down, the kernel then tries again to release it.
    func openSession(_ mode: SessionMode, _ scope: OverlayScope, _ lease: PointerEffectLease) -> SessionToken?
    /// Quick Mode started or stopped searching by name. Letters and digits are search text meanwhile.
    func setQuickSearchActive(_ active: Bool, for session: SessionToken)
    /// Whether W, A, S and D nudge from now on. That ends when the click key comes up. False if none is held.
    func setLettersNudge(_ nudge: Bool) -> Bool

    // MARK: Clicks, moves and scrolls

    /// Announces the one effect that may run next. Each needs a higher request number than the one before.
    func armPointerEffect(_ request: PointerEffectRequest) -> Bool
    /// Runs the announced effect and calls the completion once. Any other request is refused and changes nothing.
    func performPointerEffect(
        _ request: PointerEffectRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void)
    /// Ends the session before the click or the drag of this request begins. False if its button is down already, or
    /// was. Then the click or the drag goes on.
    func failOpen(unlessPressedBy request: UInt64?) -> Bool

    // MARK: Drags

    /// A press of a mouse-button key begins its click or its drag. False if Free Mode closes instead, because a scroll
    /// key is held as well.
    func beginButtonDrag(_ press: HeldPress, for session: SessionToken) -> Bool
    /// The runtime has seen the end of it.
    func endButtonDrag(for session: SessionToken)
    /// Runs one step of a drag, its down, a move or its release, and calls the completion once.
    func performDrag(
        _ request: PointerDragRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void)
    /// Called when the person has moved the mouse while Arpino moved an item, and so ended that drag.
    func setMouseTakeoverObserver(_ observer: (@Sendable (PointerDragOwner) -> Void)?)

    /// The drag key begins its drag. The pointer may then move to one item and pick it up.
    func prepareKeyDrag(_ press: DragKeyPress) -> Bool
    /// While the drag key's drag holds the item, the person aims in the grid or in Free Mode.
    func setKeyDragSteering(free: Bool, session: SessionToken) -> Bool

    // MARK: What the kernel still holds

    /// True when no button is owed a release: every button it posted is known to be up, and no press is on its way.
    var pointerReleaseDebtIsSettled: Bool { get }
    /// Called each time that this becomes true.
    func setPointerReleaseConfirmationObserver(_ observer: (@Sendable () -> Void)?)

    // MARK: Held keys
    // The answers can only refuse or withhold output. They never permit any.

    /// Reads each held key from macOS and settles those that are up.
    func confirmHeldInput(for session: SessionToken) -> HeldInputConfirmation
    /// Whether this press still begins the current hold of its key.
    func isHeldPressCurrent(_ press: HeldPress, session: SessionToken) -> Bool
    /// What the current presses support, or nil when the session is not accepted.
    func heldContributions(for session: SessionToken) -> HeldContributions?
    /// Names the current presses that an output depends on, for its last check.
    func heldInputAuthorization(
        for session: SessionToken, owner: HeldOwnerQuery?, motion: HeldContributions
    ) -> HeldInputAuthorizationDecision
    /// When the held keys must be read again, on the kernel's clock. Nil when no held key needs it. Reading what is
    /// left of the time takes no lock.
    func heldInputCheckDeadline(for session: SessionToken, periodicNanoseconds: UInt64) -> RuntimeDeadline?

    // MARK: Keys that close Free Mode

    /// Why the Free Mode of this session closed, if a key clash closed it. Answers once.
    func takeFreeModeKeyClash(for session: SessionToken) -> FreeModeKeyClash?
    /// The runtime is about to close the session, because a scroll key is held beside a drag that is not released yet.
    /// Only the kernel knows whether that is a key clash. If it is one, it ends the session itself and returns the
    /// clash.
    func failOpenForKeyClashWhileReleaseOwed(_ session: SessionToken) -> FreeModeKeyClash?
}

/// The runtime's part in the last check of each step of an effect or a drag.
struct RuntimeSubmissionChecks: Sendable {
    /// The held keys that the step depends on.
    var heldInput: RuntimeHeldInputAuthorization?
    /// Live reads of other apps, about the place of the step. They can block, so they run before every check that
    /// depends on time. A step without a button only moves the pointer there. One with a button presses it there, or
    /// that button is down already.
    var probe: @Sendable (_ place: DesktopPoint, _ withButton: Bool) -> Bool = { _, _ in true }
    /// Reads only the runtime's own state and clocks. It must not take the lock of the runtime or of the kernel.
    var isCurrent: @Sendable () -> Bool = { true }
    /// Called as soon as macOS has the move of an effect, before anything waits for its arrival. Gets the place where
    /// the pointer was before. The same rule holds.
    var moveIsMade: @Sendable (_ start: DesktopPoint?) -> Void = { _ in }
}

public enum SafetyKernelShutdownResult: Equatable, Sendable {
    case safeToTerminate
    /// A button may still be down.
    case unsafeToTerminate
}
