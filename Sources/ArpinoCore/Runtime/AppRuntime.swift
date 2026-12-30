import Foundation

/// The center of Arpino. It knows the one mode that is open, and turns keys into frames of the overlay and into clicks.
///
/// `lock` protects all state. The runtime calls the kernel under this lock, but never the overlay, the status handler
/// or a search, because those can call back. So a change returns what it leaves to do, and `carryOut` does that when
/// the lock is free (see `FollowUp`). A function whose name ends in `Locked` needs the lock.
public final class AppRuntime: @unchecked Sendable {
    // MARK: Parts

    let safetyKernel: any SafetyKernelControlling
    let overlayPresenter: any OverlayPresenting
    let frontWindowProvider: (any RuntimeFrontWindowProviding)?
    let guidedTargetProvider: (any GuidedTargetProviding)?
    let quickModeProvider: (any RuntimeQuickModeProviding)?
    let deliverStatus: @Sendable (RuntimeStatus) -> Void
    /// Asks the platform where the pointer is. That can take a while, so nobody calls it under a lock.
    let pointerLocation: @Sendable () -> DesktopPoint?
    let timers: RuntimeTimers
    let nowNanoseconds: @Sendable () -> UInt64

    // MARK: State

    let lock = NSLock()
    var runtimeSnapshot = RuntimeSnapshot(phase: .stopped)
    var environment: RuntimeEnvironment?
    /// The kernel has the same one. Nil while Arpino does not listen.
    var keyMap: KeyMap?
    /// The mode that is open. While its window is still being searched, there is only `windowSearch`.
    var openSession: OpenSession?
    var windowSearch: WindowSearch?
    /// What the person was typing on has gone. Until this time, keys can still be meant for it.
    var oldKeysEnd: UInt64 = 0
    /// Only the labels have gone, so a search by name that begins before that time still means the same.
    var namesStillCount = false
    /// The person has typed a label before the labels were there. Until this time, the next keys can belong to it.
    var earlyLabelEnd: UInt64 = 0
    /// The last place to which Arpino has moved the pointer, and how often it has moved it.
    var arrivals: (count: UInt64, place: DesktopPoint?) = (0, nil)
    let frames = OverlayFrameCounter()
    var pointerWork: PointerWork?
    var waiting = WaitingInput()
    var heldKeyCheck: HeldKeyCheck?

    var currentStatus = PreparedStatus(.stopped)
    /// Keeps the statuses in order while they are handed over. Taken before `lock`.
    let statusDeliveryLock = NSRecursiveLock()

    // Counters. They only grow, so a number tells whether something has happened since.
    var safetyGeneration: UInt64 = 0
    var pointerRequestCount: UInt64 = 0
    var guidanceAttemptCount: UInt64 = 0
    var quickSessionCount: UInt64 = 0

    #if DEBUG
    var testHooks = TestHooks()
    #endif

    // MARK: Making one

    public convenience init(
        safetyKernel: SafetyKernel, overlayPresenter: any OverlayPresenting,
        statusHandler: @escaping @Sendable (RuntimeStatus) -> Void,
        guidedTargetProvider: any GuidedTargetProviding, quickModeProvider: any RuntimeQuickModeProviding,
        frontWindowProvider: any RuntimeFrontWindowProviding,
        pointerLocation: @escaping @Sendable () -> DesktopPoint?
    ) {
        self.init(
            safetyKernel: safetyKernel as any SafetyKernelControlling, overlayPresenter: overlayPresenter,
            statusHandler: statusHandler, guidedTargetProvider: guidedTargetProvider,
            quickModeProvider: quickModeProvider, frontWindowProvider: frontWindowProvider,
            pointerLocation: pointerLocation)
    }

    /// Tests replace parts here.
    init(
        safetyKernel: any SafetyKernelControlling, overlayPresenter: any OverlayPresenting,
        statusHandler: @escaping @Sendable (RuntimeStatus) -> Void = { _ in },
        guidedTargetProvider: (any GuidedTargetProviding)? = nil,
        quickModeProvider: (any RuntimeQuickModeProviding)? = nil,
        frontWindowProvider: (any RuntimeFrontWindowProviding)? = nil,
        pointerLocation: @escaping @Sendable () -> DesktopPoint? = { nil },
        timers: RuntimeTimers = RuntimeTimers(),
        nowNanoseconds: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
    ) {
        self.safetyKernel = safetyKernel
        self.overlayPresenter = overlayPresenter
        deliverStatus = statusHandler
        self.guidedTargetProvider = guidedTargetProvider
        self.quickModeProvider = quickModeProvider
        self.frontWindowProvider = frontWindowProvider
        self.pointerLocation = pointerLocation
        self.timers = timers
        self.nowNanoseconds = nowNanoseconds
        safetyKernel.setMouseTakeoverObserver { [weak self] in self?.mouseTookOver($0) }
        safetyKernel.setPointerReleaseConfirmationObserver { [weak self] in self?.pointerReleaseConfirmed() }
    }

    /// The keyboard must never stay with a mode that nobody can close any more.
    deinit {
        if openSession != nil || windowSearch != nil { _ = closeLocked() }
    }

    public var snapshot: RuntimeSnapshot { lock.withLock { runtimeSnapshot } }
}
