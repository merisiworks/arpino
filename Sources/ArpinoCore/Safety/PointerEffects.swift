import Foundation

// A click, a move or a scroll: its plan, its request and its answer.

// MARK: The plan

/// What one request does, as a finite list of steps. Every press in it has its release.
public enum PointerEffectPlan: Equatable, Sendable {
    case moveOnly(target: DesktopPoint)
    /// One click where the pointer was when a key came up. Nothing moves the pointer there again first, because the
    /// events of a click carry their place, and the pointer goes along with them.
    case click(at: DesktopPoint, button: PointerButton = .primary)
    case moveAndClick(target: DesktopPoint, button: PointerButton = .primary, count: PointerClickCount = .one)
    case scrollOnly(PointerPixelScrollDelta)
    case lineScrollOnly(PointerLineScrollDelta)

    init(_ action: PointerAction, at target: DesktopPoint) {
        self = switch action {
        case .move: .moveOnly(target: target)
        case .click(let button, let count): .moveAndClick(target: target, button: button, count: count)
        }
    }

    /// Where its events go. Nil for a scroll, which goes wherever the pointer is.
    public var place: DesktopPoint? {
        switch self {
        case .moveOnly(let place), .click(let place, _), .moveAndClick(let place, _, _): place
        case .scrollOnly, .lineScrollOnly: nil
        }
    }

    /// Where it moves the pointer, if it does.
    var destination: DesktopPoint? {
        switch self {
        case .moveOnly(let target), .moveAndClick(let target, _, _): target
        case .click, .scrollOnly, .lineScrollOnly: nil
        }
    }

    /// The button that it presses, if any.
    public var button: PointerButton? {
        switch self {
        case .click(_, let button), .moveAndClick(_, let button, _): button
        case .moveOnly, .scrollOnly, .lineScrollOnly: nil
        }
    }

    var presses: Int { primitives.count(where: \.isPress) }

    /// One event scrolls at most this many pixels or lines on each axis.
    static let longestScroll: Int32 = 100

    /// Whether every number in the plan can be used.
    public var isValid: Bool {
        func canScroll(_ horizontal: Int32, _ vertical: Int32) -> Bool {
            let range = -Self.longestScroll...Self.longestScroll
            return range.contains(horizontal) && range.contains(vertical) && (horizontal != 0 || vertical != 0)
        }
        return switch self {
        case .scrollOnly(let delta): canScroll(delta.horizontal, delta.vertical)
        case .lineScrollOnly(let delta): canScroll(delta.horizontal, delta.vertical)
        case .moveOnly(let place), .click(let place, _), .moveAndClick(let place, _, _): place.isFinite
        }
    }

    public var primitives: [PointerEffectPrimitive] {
        switch self {
        case .moveOnly(let target): [.move(to: target)]
        case .click(_, let button): [.buttonDown(button), .buttonUp(button)]
        case .moveAndClick(let target, let button, let count):
            [.move(to: target)] + (1...count.rawValue).flatMap { _ in [.buttonDown(button), .buttonUp(button)] }
        case .scrollOnly(let delta): [.scroll(delta)]
        case .lineScrollOnly(let delta): [.lineScroll(delta)]
        }
    }
}

/// The click counts that macOS knows.
public enum PointerClickCount: Int, CaseIterable, Sendable {
    case one = 1
    case two = 2
    case three = 3
}

public enum PointerButton: CaseIterable, Sendable {
    case primary
    case secondary
    case middle
    case back
    case forward

    /// The word for this button on the overlay and for VoiceOver.
    public var name: String {
        switch self {
        case .primary: "Left"
        case .secondary: "Right"
        case .middle: "Middle"
        case .back: "Back"
        case .forward: "Forward"
        }
    }
}

/// One step of a plan: one event.
public enum PointerEffectPrimitive: Equatable, Sendable {
    case move(to: DesktopPoint)
    case buttonDown(PointerButton)
    case buttonUp(PointerButton)
    case scroll(PointerPixelScrollDelta)
    case lineScroll(PointerLineScrollDelta)

    public var isMove: Bool { if case .move = self { true } else { false } }
    public var isPress: Bool { if case .buttonDown = self { true } else { false } }
    public var isRelease: Bool { if case .buttonUp = self { true } else { false } }
}

/// A scroll by pixels, as a trackpad does it. macOS has this name for the unit, but one of them is a point, also on a
/// Retina display. As in the events of macOS, up and left are positive.
///
/// macOS treats a scroll by lines as another kind of event. So it has its own type, and neither can turn into the other
/// by accident.
public struct PointerPixelScrollDelta: Equatable, Sendable {
    public let horizontal: Int32
    public let vertical: Int32

    public init(horizontal: Int32, vertical: Int32) {
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

/// A scroll by lines, as a mouse wheel does it. Up and left are positive.
public struct PointerLineScrollDelta: Equatable, Sendable {
    public let horizontal: Int32
    public let vertical: Int32

    public init(horizontal: Int32, vertical: Int32) {
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

// MARK: The request

/// The versions of everything that a request was made for. If one of them has changed, the request is out of date.
public struct PointerEffectGenerations: Equatable, Sendable {
    /// The settings.
    public let configuration: UInt64
    /// The displays and their arrangement.
    public let display: UInt64
    /// The permissions of macOS, and whether Arpino may click.
    public let capability: UInt64
    /// The overlay that the person sees.
    public let presentation: UInt64
    /// The number of this request. It never begins again, so it also tells the requests of two sessions apart.
    public let request: UInt64

    public init(
        configuration: UInt64,
        display: UInt64,
        capability: UInt64,
        presentation: UInt64,
        request: UInt64
    ) {
        self.configuration = configuration
        self.display = display
        self.capability = capability
        self.presentation = presentation
        self.request = request
    }
}

/// The settings, displays and permissions that a session was opened with. The kernel refuses a request for others.
struct PointerEffectLease: Equatable, Sendable {
    let configurationGeneration: UInt64
    let displayGeneration: UInt64
    let capabilityGeneration: UInt64

    func matches(_ generations: PointerEffectGenerations) -> Bool {
        generations.configuration == configurationGeneration
            && generations.display == displayGeneration
            && generations.capability == capabilityGeneration
    }
}

/// What happens to the session after the effect. The kernel refuses a request whose plan does not fit its policy.
public enum PointerEffectCompletionPolicy: Equatable, Sendable {
    case endSession
    /// Quick Mode stays open after a click.
    case continueQuickSession
    /// Continuous Grid goes on after a click or a move.
    case continueContinuousGridSession
    /// Free Mode goes on after a move or a scroll.
    case continueFreeModeSession
    /// The grid stays open after the pointer moved to a found control, which this release allows once.
    case continueGuidedSelection(GuidedMoveRelease)
    /// The pointer has moved to the item, and the drag key now picks it up.
    case continueDragPickup
    /// The pointer has moved to what was chosen, and Free Mode opens there.
    case openFreeMode

    /// Whether the mode stays open for one more click. The person can type its spot or label at any time.
    var allowsTheNextClick: Bool {
        switch self {
        case .continueQuickSession, .continueContinuousGridSession: true
        case .endSession, .continueFreeModeSession, .continueGuidedSelection, .continueDragPickup, .openFreeMode:
            false
        }
    }

    /// Whether the same mode goes on after the effect.
    var keepsItsMode: Bool {
        switch self {
        case .continueQuickSession, .continueContinuousGridSession, .continueFreeModeSession,
             .continueGuidedSelection, .continueDragPickup: true
        case .endSession, .openFreeMode: false
        }
    }
}

public struct PointerEffectRequest: Equatable, Sendable {
    public let effectID: String
    public let session: SessionToken
    public let generations: PointerEffectGenerations
    public let plan: PointerEffectPlan
    public let completionPolicy: PointerEffectCompletionPolicy
    /// For the lines of a scroll key: the number of its press (`KeyDecision.routedAt`). A button key that came later
    /// takes them back. Nil for everything else. Then only keys count that come after its held keys were named, or
    /// after the kernel took it if it has none.
    public let routedAt: UInt64?
    /// The modifiers of the key that asked for the click. Its presses and releases carry them.
    public let modifiers: Set<KeyModifier>
    /// Before a button goes down there, macOS or an app is asked what lies at the place. Many apps show something else
    /// as soon as the pointer is over it. So the question must come after the move: Arpino asks when it has heard the
    /// move behind the listeners of all other programs, where the app gets it next.
    public let placeIsChecked: Bool

    public init(
        effectID: String,
        session: SessionToken,
        generations: PointerEffectGenerations,
        plan: PointerEffectPlan,
        completionPolicy: PointerEffectCompletionPolicy = .endSession,
        routedAt: UInt64? = nil,
        modifiers: Set<KeyModifier> = [],
        placeIsChecked: Bool = false
    ) {
        self.effectID = effectID
        self.session = session
        self.generations = generations
        self.plan = plan
        self.completionPolicy = completionPolicy
        self.routedAt = routedAt
        self.modifiers = modifiers
        self.placeIsChecked = placeIsChecked
    }

    /// The modifiers that the event of one step carries. The way to the place of a click has none.
    public func modifiers(of step: PointerEffectPrimitive) -> Set<KeyModifier> {
        step.isPress || step.isRelease ? modifiers : []
    }
}

// MARK: The answer

enum PointerEffectRejection: Error, Equatable, Sendable {
    /// Something has changed since the request, for example the session, the displays, the permission or the control.
    case staleLease
    case invalidRequest
    case capabilityUnavailable
}

enum PointerEffectOutcome: Equatable, Sendable {
    /// Every event of the plan is posted. A mere move and each release have also arrived.
    case committed
    /// The keys or the runtime's own check have refused it, and no button went down. The session goes on until the
    /// runtime ends it. The pointer can have moved.
    case withheld
    /// Refused before macOS got anything. The session is over.
    case rejected(PointerEffectRejection)
    /// Something failed, and no button is down. The session is over.
    case failedAndCleaned
    /// Something failed, and a button may still be down. The kernel keeps it recorded, and nothing new can start until
    /// it is released.
    case cleanupUncertain
}

/// How an effect ended. Every effect gets exactly one answer.
struct PointerEffectAcknowledgement: Equatable, Sendable {
    let request: PointerEffectRequest
    let outcome: PointerEffectOutcome
    /// How often macOS got the down of its button. After the first one, nobody may say that nothing was clicked.
    var presses = 0
    /// The pointer did not go where this effect had sent it, or nobody can say that it did.
    var moveHasFailed = false

    /// What the person should hear if the mode closes now.
    var closingReason: ClosingReason? {
        switch outcome {
        case .committed, .withheld, .rejected: nil
        case .failedAndCleaned, .cleanupUncertain:
            moveHasFailed ? .pointerDidNotMove
                : presses > 0 && presses < request.plan.presses ? .clickWasCutShort : nil
        }
    }
}
