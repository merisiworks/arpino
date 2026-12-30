import Testing
@testable import ArpinoCore

/// The drag key drags an item without a mouse-button key. One press of it lets the runtime move the pointer to the item
/// and then press the button there, once. From then on, the drag is like any other, see `KernelDragTests`.
@Suite("How the drag key picks up its item")
struct KernelPickupTests {
    // MARK: The pickup

    @Test("The pointer moves to the item, and the button goes down there or nowhere", arguments: [false, true])
    func pickup(freeMode: Bool) throws {
        let drag = try KeyDrag(freeMode: freeMode)
        #expect(try drag.moveToTheItem().isComplete)
        let owner = try drag.session.pickUp()
        #expect(owner.isPickup)
        #expect(try drag.session.drag(.move(owner: owner, target: DesktopPoint(x: 3, y: 4))).outcome == .moved(owner))
        #expect(try drag.session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(drag.pointer.dragPlaces == [.somewhere])
        #expect(drag.pointer.primitives == [
            .move(to: .somewhere), .buttonDown(.primary), .move(to: DesktopPoint(x: 3, y: 4)), .buttonUp(.primary),
        ])
    }

    @Test("The button does not go down before the pointer is at the item", arguments: [false, true])
    func tooEarly(theMoveHasBegun: Bool) throws {
        let drag = try KeyDrag(), session = drag.session, answers = Collector<PointerDragAcknowledgement?>()
        let press: @Sendable () -> Void = { answers.append(try? session.drag(.begin(button: .primary))) }
        if theMoveHasBegun { drag.pointer.once(.preparing, press) } else { press() }
        #expect(try drag.moveToTheItem().isComplete)
        #expect(try answers.first()?.outcome == .rejected(.invalidRequest))
        #expect(drag.pointer.primitives == [.move(to: .somewhere)])
        _ = try session.pickUp()
    }

    @Test("The drag key presses only the primary button")
    func otherButton() throws {
        let drag = try KeyDrag()
        #expect(try drag.moveToTheItem().isComplete)
        #expect(try drag.session.drag(.begin(button: .secondary)).outcome == .rejected(.invalidRequest))
        #expect(drag.pointer.heldButtons.isEmpty)
        _ = try drag.session.pickUp()
    }

    @Test("Until the item is picked up, the kernel takes no other request, and closes the mode",
          arguments: OtherRequest.allCases)
    private func otherRequest(_ other: OtherRequest) throws {
        let drag = try KeyDrag(freeMode: other == .stepOfFreeMode)
        if other == .secondMove { #expect(try drag.moveToTheItem().isComplete) }
        let events = drag.pointer.events
        #expect(!drag.kernel.armPointerEffect(other.request(during: drag)))
        #expect(drag.pointer.events == events && !drag.kernel.hasOpenMode())
    }

    @Test("A step of Free Mode that is on its way still ends when a drag begins, and then comes the move to the item")
    func stepOnItsWay() throws {
        let stage = KernelStage(), kernel = stage.kernel, session = try stage.openSession(freeMode: true)
        let hasBegun = Locked(false), elsewhere = DesktopPoint(x: 30, y: 40)
        stage.pointer.once(.preparing) {
            hasBegun.value = kernel.press("U").intent.dragKey.map(kernel.prepareKeyDrag) == true
        }
        #expect(try session.perform(
            .moveOnly(target: elsewhere), completionPolicy: .continueFreeModeSession).isComplete)
        #expect(hasBegun.value)
        #expect(try session.perform(.moveOnly(target: .somewhere), completionPolicy: .continueDragPickup).isComplete)
        _ = try session.pickUp()
        #expect(stage.pointer.moves == [elsewhere, .somewhere] && stage.pointer.heldButtons == [.primary])
    }

    /// The runtime decides whether it goes on: only if the person has already chosen where the item goes.
    @Test("With Hold, the pickup can go on after the release of the drag key, but not if its release was lost",
          arguments: [true, false])
    func releaseDuringThePickup(releaseCame: Bool) throws {
        let stage = KernelStage(.steadyHold), kernel = stage.kernel, session = try stage.openSession()
        let keyIsDown = Locked(true)
        kernel.setKeyStateProbe { _ in keyIsDown.value }
        let press = try #require(kernel.press("U").intent.dragKey)
        #expect(kernel.prepareKeyDrag(press))
        #expect(try session.perform(.moveOnly(target: .somewhere), completionPolicy: .continueDragPickup).isComplete)
        guard case .authorized(let held) = kernel.heldInputAuthorization(
            for: session.token, owner: .dragKey(press, mayBeUp: true), motion: HeldContributions())
        else { throw SessionRefused() }
        stage.pointer.once(.preparing) {
            keyIsDown.value = false
            if releaseCame { kernel.release("U") }
        }
        let answer = try session.drag(.begin(button: .primary), held: held)
        #expect((answer.outcome.heldOwner != nil) == releaseCame)
        #expect(stage.pointer.heldButtons == (releaseCame ? [.primary] : []))
    }

    // MARK: Which press may do this

    /// The runtime hears of the press a little later. By then, much can have changed.
    @Test("A drag does not begin if something else came after the press of its key", arguments: Obstacle.allCases)
    private func obstacle(_ obstacle: Obstacle) throws {
        let stage = KernelStage()
        let session = try stage.openSession(freeMode: obstacle == .scrollKey || obstacle == .otherDrag)
        let press = try #require(stage.kernel.press("U").intent.dragKey)
        try obstacle.happen(in: session, on: stage)
        #expect(!stage.kernel.prepareKeyDrag(press))
    }

    /// The first tap of the drag key begins the drag, and the second one picks up the item. The third one can already
    /// be down before the pointer is at the item.
    @Test("The pointer goes to the item only once the drag has begun, however often its key was tapped since",
          arguments: [false, true], [0, 1, 2])
    func moveNeedsTheDrag(hasBegun: Bool, laterTaps: Int) throws {
        let stage = KernelStage(), kernel = stage.kernel, session = try stage.openSession()
        let press = try #require(kernel.press("U").intent.dragKey)
        kernel.release("U")
        if hasBegun { #expect(kernel.prepareKeyDrag(press)) }
        for _ in 0..<laterTaps { kernel.tap("U") }
        let move = session.request(.moveOnly(target: .somewhere), completionPolicy: .continueDragPickup)
        #expect(kernel.armPointerEffect(move) == hasBegun)
    }

    // MARK: Keys that are held already

    @Test("An arrow key that is still held when the drag begins nudges nothing any more")
    func nudgeFromBefore() throws {
        let stage = KernelStage(), kernel = stage.kernel
        _ = try stage.openSession()
        kernel.press("ArrowUp")
        let press = try #require(kernel.press("U").intent.dragKey)
        #expect(kernel.prepareKeyDrag(press))
        #expect(kernel.keepHolding("ArrowUp") == .consume() && kernel.release("ArrowUp") == .consume())
    }

    /// Free Mode cannot scroll and drag at once. Comma and M together scroll nowhere, but Comma alone scrolls down.
    @Test("Scroll keys that were held before the drag do nothing until they are pressed again")
    func scrollKeysFromBefore() throws {
        let stage = KernelStage(), kernel = stage.kernel
        _ = try stage.openSession(freeMode: true)
        kernel.press("Comma")
        kernel.press("M")
        let press = try #require(kernel.press("U").intent.dragKey)
        #expect(kernel.prepareKeyDrag(press))
        #expect(kernel.release("M") == .consume())
        #expect(kernel.hasOpenMode(), "The drag goes on")
    }

    // MARK: Between the grid and Free Mode

    @Test("While the item is held, the keys can change to those of Free Mode and back")
    func steering() throws {
        let drag = try KeyDrag(), kernel = drag.kernel, token = drag.session.token
        #expect(try drag.moveToTheItem().isComplete)
        let owner = try drag.session.pickUp()
        #expect(kernel.press("W") == .consume(.selectionKey("W")))
        kernel.release("W")

        #expect(kernel.setKeyDragSteering(free: true, session: token))
        #expect(kernel.press("W") == .consume(.freeModeDirection(.up, isHeld: true)))
        #expect(kernel.press("K") == .consume(.freeModeSpeed(.fast2, isHeld: true)))
        #expect(kernel.setKeyDragSteering(free: false, session: token))
        #expect(kernel.heldContributions(for: token) == HeldContributions(), "W and K do not move the item any more")
        kernel.release("W")
        #expect(kernel.press("W") == .consume(.selectionKey("W")))
        #expect(try drag.session.drag(.release(owner: owner)).outcome == .released(owner))
    }

    @Test("They can change during the pickup too, and it goes on")
    func steeringDuringAStep() throws {
        let drag = try KeyDrag(), kernel = drag.kernel, token = drag.session.token
        let answers = Collector<Bool>()
        for free in [true, false] {
            drag.pointer.once(.preparing) { answers.append(kernel.setKeyDragSteering(free: free, session: token)) }
            if free { #expect(try drag.moveToTheItem().isComplete) } else { _ = try drag.session.pickUp() }
        }
        #expect(answers.waitForCount(2) && answers.values == [true, true])
        #expect(kernel.press("W") == .consume(.selectionKey("W")))
    }

    @Test("They do not change for an earlier session or without the drag key")
    func noSteering() throws {
        let drag = try KeyDrag(), kernel = drag.kernel, earlier = drag.session.token
        #expect(!SafetyKernel.ready().setKeyDragSteering(free: true, session: earlier))
        kernel.forceFailOpen()
        kernel.drainPointerCleanupForTests()
        try drag.session.reopen()
        #expect(!kernel.setKeyDragSteering(free: true, session: earlier))
        #expect(!kernel.setKeyDragSteering(free: true, session: drag.session.token))
    }
}

// MARK: - Helpers

/// A mode in which the person has pressed the drag key, and the runtime may pick up the item with that press.
private struct KeyDrag {
    let pointer: FakePointer
    let kernel: SafetyKernel
    let session: KernelSession
    let press: DragKeyPress

    init(freeMode: Bool = false) throws {
        let stage = KernelStage()
        pointer = stage.pointer
        kernel = stage.kernel
        session = try stage.openSession(freeMode: freeMode)
        press = try #require(kernel.press("U").intent.dragKey)
        guard kernel.prepareKeyDrag(press) else { throw SessionRefused() }
    }

    func moveToTheItem() throws -> PointerEffectAcknowledgement {
        try session.perform(.moveOnly(target: .somewhere), completionPolicy: .continueDragPickup)
    }
}

/// A request that is not the one move to the item.
private enum OtherRequest: CaseIterable, Sendable {
    case click, moveToNowhere, secondMove
    /// The move does not say that it is for the drag key.
    case plainMove, stepOfFreeMode
    /// The drag key is up, so no key of the grid is held.
    case clickOfContinuousGrid

    func request(during drag: KeyDrag) -> PointerEffectRequest {
        if self == .clickOfContinuousGrid { drag.kernel.release("U") }
        let plan: PointerEffectPlan = switch self {
        case .click, .clickOfContinuousGrid: .moveAndClick(target: .somewhere)
        case .moveToNowhere: .moveOnly(target: DesktopPoint(x: .nan, y: 2))
        default: .moveOnly(target: .somewhere)
        }
        let policy: PointerEffectCompletionPolicy = switch self {
        case .plainMove: .endSession
        case .stepOfFreeMode: .continueFreeModeSession
        case .clickOfContinuousGrid: .continueContinuousGridSession
        default: .continueDragPickup
        }
        return drag.session.request(plan, completionPolicy: policy)
    }
}

/// What can come between the press of the drag key and the start of its drag.
private enum Obstacle: CaseIterable, Sendable {
    // The person.
    case scrollKey, otherDrag, keyRecording
    // The app.
    case click, otherDragKey, failOpen
    case noPermission

    func happen(in session: KernelSession, on stage: KernelStage) throws {
        let kernel = stage.kernel
        switch self {
        case .scrollKey:
            kernel.release("U")
            kernel.press("Comma")
        case .otherDrag: _ = try session.pickUp()
        case .keyRecording: kernel.setPassesEveryKey(true)
        case .click: #expect(kernel.armPointerEffect(session.request(.click())))
        case .otherDragKey: kernel.setKeyMap(.testing(settings: try .testing(["drag.key": "I"])))
        case .failOpen: kernel.forceFailOpen()
        case .noPermission: stage.hasPermission.value = false
        }
    }
}
