@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac

// What the tests of the pointer output share: one display, one place for the pointer, one request, and the output
// itself on a stand-in for macOS.

/// Where the pointer is and where a request points, unless a test says otherwise. It lies between whole points on
/// purpose.
let nativePointerTarget = DesktopPoint(x: 1_383.75, y: 21.09375)
/// The whole point at which the output posts an event for that target.
let postedPointerTarget = CGPoint(x: 1_384, y: 21)

func pointerAuthority(
    isOpen: Bool = true,
    capabilityGeneration: UInt64 = 17,
    displaySnapshot: DisplaySnapshot = .oneDisplay,
    hasPermission: Bool = true
) -> MacPointerOutputAuthority {
    MacPointerOutputAuthority(isOpen: isOpen, capabilityGeneration: capabilityGeneration,
                              displaySnapshot: displaySnapshot, hasPermission: hasPermission)
}

/// Pointer Actions is on, and the requests below are current.
let readyPointerAuthority = pointerAuthority()

/// A second display lies to the left of the first one.
let twoDisplaySnapshot = DisplaySnapshot(
    generation: 11, displays: [
        DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_440, height: 900)),
        DisplayDescriptor(id: 2, frame: DesktopRect(x: -1_440, y: 0, width: 1_440, height: 900)),
    ])

let twoDisplayPointerAuthority = pointerAuthority(displaySnapshot: twoDisplaySnapshot)

/// What a click or a drag step can lose while it is on its way.
enum LostAuthority: CaseIterable, Sendable {
    case nothing
    /// The runtime does not want it any more.
    case request
    case session
    /// Arpino's own record says that it may not post.
    case permission
    case capabilityGeneration
    /// The displays are not those that the step was planned for.
    case displays
    /// macOS says that Arpino may not post.
    case accessibility
}

/// What a click needs until the moment it is posted. A test takes one of these things away.
struct ClickAuthority: Sendable {
    let output = Locked(readyPointerAuthority)
    let isWanted = Locked(true)
    let kernel = Locked<SafetyKernel?>(nil)

    func lose(_ what: LostAuthority) {
        switch what {
        case .nothing, .accessibility: break
        case .request: isWanted.value = false
        case .session: kernel.value?.forceFailOpen()
        case .permission: output.value = pointerAuthority(hasPermission: false)
        case .capabilityGeneration: output.value = pointerAuthority(capabilityGeneration: 18)
        case .displays:
            output.value = pointerAuthority(displaySnapshot: DisplaySnapshot(
                generation: 12, displays: DisplaySnapshot.oneDisplay.displays))
        }
    }
}

/// The app's pointer output on a stand-in for macOS. The defaults let every step through, so a test names only what it
/// is about.
func pointerOutput(
    _ mouse: FakeMouse = FakeMouse(),
    authority: @escaping @Sendable () -> MacPointerOutputAuthority = { readyPointerAuthority },
    pressWillFollow: @escaping MacPointerEffectOutput.PressNotice = { _ in {} },
    typingIsProtected: @escaping @Sendable () -> Bool = { false },
    doubleClickInterval: @escaping @Sendable () -> TimeInterval = { 5 }
) -> MacPointerEffectOutput {
    MacPointerEffectOutput(
        authority: authority,
        currentPointerLocation: { mouse.pointer },
        poster: mouse.poster,
        arrivals: mouse.arrivals,
        pressWillFollow: pressWillFollow,
        typingIsProtected: typingIsProtected,
        doubleClickInterval: doubleClickInterval,
        monotonicNowNanoseconds: { mouse.nowNanoseconds }
    )
}

extension MacPointerEffectOutput {
    /// One step of a click, a move or a scroll, as the kernel asks for it. `isWanted` stands for the kernel's own
    /// checks right before the event.
    func step(_ primitive: PointerEffectPrimitive, didSubmit: @escaping @Sendable () -> Void = {},
              isWanted: @escaping @Sendable () -> Bool = { true }) -> PointerPrimitiveOutputResult {
        post(primitive, submissionProbe: { _ in true }, submissionIsCurrent: isWanted) { _ in didSubmit() }
    }

    /// One step of a drag. A press without a place goes where the pointer is.
    func dragStep(_ primitive: PointerDragPrimitive, _ owner: PointerDragOwner, from start: DesktopPoint? = nil,
                  didSubmit: @escaping @Sendable () -> Void = {}) -> PointerPrimitiveOutputResult {
        postDrag(primitive, owner: owner, from: start, submissionProbe: { _ in true },
                 submissionIsCurrent: { true }, holdIsCurrent: { true }, didSubmit: didSubmit)
    }

    /// All steps of a request, from its beginning to its end. The result is empty when the output does not take the
    /// request.
    func perform(_ request: PointerEffectRequest) -> [PointerPrimitiveOutputResult] {
        guard begin(request) == .ready else { return [] }
        defer { finish(effectID: request.effectID) }
        return request.plan.primitives.map { step($0) }
    }
}

func nativePointerRequest(
    effectID: String = "native-pointer-effect",
    displayGeneration: UInt64 = 11,
    target: DesktopPoint = nativePointerTarget,
    plan: PointerEffectPlan? = nil,
    scope: OverlayScope = .display,
    mode: SessionMode = .grid,
    completionPolicy: PointerEffectCompletionPolicy = .endSession,
    modifiers: Set<KeyModifier> = []
) -> PointerEffectRequest {
    PointerEffectRequest(
        effectID: effectID,
        session: SessionToken(number: 1, mode: mode, scope: scope),
        generations: PointerEffectGenerations(
            configuration: 7,
            display: displayGeneration,
            capability: 17,
            presentation: 4,
            request: 1
        ),
        plan: plan ?? .moveAndClick(target: target),
        completionPolicy: completionPolicy,
        modifiers: modifiers
    )
}

/// As Free Mode asks for it.
func requestInFreeMode(_ plan: PointerEffectPlan) -> PointerEffectRequest {
    nativePointerRequest(plan: plan, mode: .free)
}

/// The click that ends Free Mode. It goes where the pointer was when its key came up.
let clickThatEndsFreeMode = requestInFreeMode(.click(at: nativePointerTarget))

/// A new owner on every call, also for the same button and request.
func nativeDragOwner(_ button: PointerButton = .primary, modifiers: Set<KeyModifier> = [], isPickup: Bool = false,
                     request: PointerEffectRequest = nativePointerRequest()) -> PointerDragOwner {
    PointerDragOwner(session: request.session, button: button, modifiers: modifiers, isPickup: isPickup,
                     generations: request.generations)
}

/// Each pointer button with the events and the button number that macOS uses for it.
let fiveNativeButtonCases: [(PointerButton, CGEventType, CGEventType, Int64)] = [
    (.primary, .leftMouseDown, .leftMouseUp, 0),
    (.secondary, .rightMouseDown, .rightMouseUp, 1),
    (.middle, .otherMouseDown, .otherMouseUp, 2),
    (.back, .otherMouseDown, .otherMouseUp, 3),
    (.forward, .otherMouseDown, .otherMouseUp, 4),
]

/// The events of `count` clicks at one point: a move, and then presses and releases.
func clickEventTypes(_ count: Int, down: CGEventType = .leftMouseDown,
                     up: CGEventType = .leftMouseUp) -> [CGEventType] {
    [.mouseMoved] + (0..<count).flatMap { _ in [down, up] }
}

func draggedEventType(_ button: PointerButton) -> CGEventType {
    switch button {
    case .primary: .leftMouseDragged
    case .secondary: .rightMouseDragged
    case .middle, .back, .forward: .otherMouseDragged
    }
}

// MARK: - Events

/// A posted event, as far as most tests look at it.
struct PostedPointerEvent: Equatable, Sendable {
    let type: CGEventType
    let location: CGPoint
    let buttonNumber: Int64
    let clickState: Int64
    let sourceMarker: UInt64
    let flags: CGEventFlags
    /// The movement that it reports, as [x, y].
    let delta: [Int64]

    /// An event of Arpino. macOS sets the flag that says "do not merge this event" in all of them.
    init(_ type: CGEventType, at location: CGPoint, buttonNumber: Int64 = 0, clickState: Int64 = 0,
         flags: CGEventFlags = .maskNonCoalesced, delta: [Int64] = [0, 0]) {
        self.type = type
        self.location = location
        self.buttonNumber = buttonNumber
        self.clickState = clickState
        sourceMarker = MacEventIdentity.sourceMarker
        self.flags = flags
        self.delta = delta
    }

    init(_ event: CGEvent) {
        type = event.type
        location = event.location
        buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
        clickState = event.getIntegerValueField(.mouseEventClickState)
        sourceMarker = UInt64(bitPattern: event.getIntegerValueField(.eventSourceUserData))
        flags = event.flags
        delta = [.mouseEventDeltaX, .mouseEventDeltaY].map { event.getIntegerValueField($0) }
    }
}
