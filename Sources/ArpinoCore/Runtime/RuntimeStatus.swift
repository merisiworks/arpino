import Foundation

// What the runtime tells the rest of the app: its status for the menu, and tokens for work that must not outlive a
// change.

// MARK: Status

public enum RuntimeStatus: Equatable, Sendable {
    case ready
    case modeOpen
    /// Arpino is ready again. A mode has closed for this reason, or it did not open.
    case modeClosed(ClosingReason)
    case paused
    case unavailable(RuntimeUnavailableReason)
    case stopped
    case quitting
}

/// Why Arpino does not listen.
public enum RuntimeUnavailableReason: Equatable, Sendable {
    case noPermission
    /// macOS took the permission away while Arpino was in use.
    case permissionLost
    case noDisplay
    case tapFailure
    case runtimeHeartbeatStalled
    case systemSessionUnavailable
    /// A mouse button may still be down. Until its release is confirmed, no mode opens and every key goes to the front
    /// app.
    case pointerReleaseUnconfirmed
}

/// Why a mode closed although the person did not leave it, or why it did not open.
public enum ClosingReason: Equatable, Sendable {
    /// No window in front can have the mode.
    case window(RuntimeWindowFailure)
    /// Right before the click, nobody could say any more that the control was still there. It moved, the page scrolled,
    /// or the answer came too late.
    case controlChanged
    /// A key that goes to the app in front came before the click.
    case clickCancelledByKey
    /// The person scrolled before the click, so something else can be at its place.
    case clickCancelledByScroll
    /// Another app came to the front before the click.
    case clickCancelledByAppChange
    /// The same about the front window, if the click belongs to that: its grid or Quick Mode was open.
    case clickCancelledByWindowChange
    /// A drag in the grid of a window ends in the same way. Its item drops where it is.
    case dragEndedByWindowChange
    /// The person moved the pointer while Arpino moved an item. The item drops there.
    case dragEndedByMouse
    /// Keys that cannot be held together have closed Free Mode.
    case keyClash(FreeModeKeyClash)
    /// The person took the pointer to another display with the mouse, and Free Mode works only on its own.
    case pointerOnOtherDisplay
    /// The pointer did not go where a key had sent it, or not in time. The next click would go to the wrong place.
    case pointerDidNotMove
    /// A double or triple click took too long. macOS would not have counted the next press to the one before.
    case clickWasCutShort
    /// Nobody can say whether the item of a drag has got to where it was sent. It drops there.
    case dragIsUncertain
}

/// What the app reports to the runtime when macOS takes something away.
public enum RuntimeSafetyFailure: Equatable, Sendable {
    case permissionLost
    case tapFailure
    case systemSessionUnavailable
}

/// How the runtime stands at one moment.
public struct RuntimeCondition: Equatable, Sendable {
    public var phase: RuntimePhase
    public var status: RuntimeStatus
    /// macOS has not confirmed that every button is up. Arpino has stopped then, for whatever reason.
    public var releaseIsUnconfirmed: Bool
    /// The first thing that Arpino needs and does not have now, also when it stopped for another reason.
    public var missing: RuntimeUnavailableReason?

    public init(
        phase: RuntimePhase, status: RuntimeStatus, releaseIsUnconfirmed: Bool = false,
        missing: RuntimeUnavailableReason? = nil
    ) {
        self.phase = phase
        self.status = status
        self.releaseIsUnconfirmed = releaseIsUnconfirmed
        self.missing = missing
    }
}

/// A status that is ready to be published. Every new one replaces the one before, and only the latest is published. So
/// an old status cannot arrive after a newer one.
final class PreparedStatus: Sendable {
    /// How the status tells the person that a mouse button may still be down.
    enum Release: Equatable {
        /// The status is the release warning. It stands in place of this one, which follows when every button is up.
        case inPlace(of: RuntimeStatus)
        /// The status is a pause or a failure and keeps its own words. The menu shows the release beside it.
        case besideStatus
    }

    let status: RuntimeStatus
    let release: Release?

    init(_ status: RuntimeStatus, release: Release? = nil) {
        self.status = status
        self.release = release
    }
}

// MARK: Phase

public enum RuntimePhase: Equatable, Sendable {
    case stopped
    case ready
    case modeOpen
    case paused
    case unavailable
    case quitting
}

public struct RuntimeSnapshot: Equatable, Sendable {
    public let phase: RuntimePhase
    /// The number of the overlay's current frame.
    let activePresentationGeneration: UInt64?
    /// The number of the latest frame that is known to be on screen.
    let visiblyPresentedGeneration: UInt64?

    public init(
        phase: RuntimePhase, activePresentationGeneration: UInt64? = nil, visiblyPresentedGeneration: UInt64? = nil
    ) {
        self.phase = phase
        self.activePresentationGeneration = activePresentationGeneration
        self.visiblyPresentedGeneration = visiblyPresentedGeneration
    }
}

// MARK: Tokens
// Each holds the safety generation, which grows with every pause, failure and stop. Work that began before such a
// moment is then recognized and dropped.

/// Allows one Resume to bring the runtime back after a failure.
public struct RuntimeExplicitRecoveryToken: Equatable, Sendable {
    let safetyGeneration: UInt64
}

/// Allows the keyboard tap to start, if the runtime is still ready by then.
public struct RuntimeInputStartToken: Equatable, Sendable {
    let safetyGeneration: UInt64
}
