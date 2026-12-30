@preconcurrency import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// What the posted events carry, and what the log says about the steps.

/// No modifier, each one, and all of them.
private let clickModifiers: [Set<KeyModifier>] = [[]] + KeyModifier.allCases.map { [$0] } + [Set(KeyModifier.allCases)]

/// What the events of a click with these modifiers have to carry. It is written out here, so that a slip in the app's
/// table shows.
private func flags(of modifiers: Set<KeyModifier>) -> CGEventFlags {
    let masks: [KeyModifier: CGEventFlags] = [
        .control: .maskControl, .option: .maskAlternate, .shift: .maskShift, .command: .maskCommand,
    ]
    return modifiers.reduce(.maskNonCoalesced) { $0.union(masks[$1]!) }
}

/// macOS copies the held keys, Caps Lock and more into each new event. The app replaces all of that.
@Test("The press and the release of a click carry the modifiers of its key and nothing else. The way there has none",
      arguments: clickModifiers, [false, true])
func clickCarriesTheModifiersOfItsKey(modifiers: Set<KeyModifier>, needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse)
    let request = nativePointerRequest(modifiers: modifiers)
    #expect(output.begin(request) == .ready)
    #expect(output.step(.move(to: nativePointerTarget)) == .posted)
    #expect(output.step(.buttonDown(.primary)) == .posted)
    #expect(output.step(.buttonUp(.primary), isWanted: { !needsRecovery })
        == (needsRecovery ? .failedBeforePosting : .posted))
    output.finish(effectID: request.effectID)
    if needsRecovery { #expect(output.releaseForRecovery(.primary, expectedOwner: request) == .posted) }

    #expect(mouse.events.map(\.flags) == [.maskNonCoalesced, flags(of: modifiers), flags(of: modifiers)])
}

@Test("Every event of a drag carries the modifiers of its key, also the release that ends it early",
      arguments: clickModifiers, [false, true])
func dragCarriesTheModifiersOfItsKey(modifiers: Set<KeyModifier>, needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse)
    let owner = nativeDragOwner(modifiers: modifiers)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.move(to: nativePointerTarget), owner) == .posted)
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted)
    #expect(mouse.events.map(\.flags) == Array(repeating: flags(of: modifiers), count: 3))
}

/// macOS drops an event that means nothing, so the marker is a move.
@Test("A marker is a move with a number, and a part of the drag while Arpino holds a button",
      arguments: [nil] + PointerButton.allCases.map(Optional.some))
func markerIsAMoveWithANumber(button: PointerButton?) throws {
    let marker = MacPointerArrivals.Marker(
        point: nativePointerTarget, button: button, clickState: button == nil ? 0 : 2,
        modifiers: button == nil ? [] : [.shift])
    let event = try #require(MacPointerEventFactory.event(marker, number: 4_711))
    #expect(PostedPointerEvent(event) == PostedPointerEvent(
        button.map(draggedEventType) ?? .mouseMoved, at: CGPoint(x: nativePointerTarget.x, y: nativePointerTarget.y),
        buttonNumber: button.map { MacPointerButtonEvents($0).number } ?? 0, clickState: marker.clickState,
        flags: flags(of: marker.modifiers)))
    #expect(event.isFromArpino && event.type == marker.type)
    #expect(event.getIntegerValueField(.mouseEventNumber) == 4_711)
    #expect(MacPointerEventFactory.event(.init(point: DesktopPoint(x: .nan, y: 1), button: button), number: 1) == nil)
}

/// A listener waits for exactly its number. If an event gave back another one, no click on a control could begin.
@Test("An event gives back every number that a listener can have, and after the last one comes the first one again")
func numbersOfListeners() throws {
    let event = try #require(MacPointerEventFactory.event(
        .init(point: nativePointerTarget, button: nil), number: 0))
    var number: Int64 = 0, wrong: [Int64] = []
    repeat {
        number = MacEventListener.number(after: number)
        MacPointerEventFactory.setNumber(number, of: event)
        if event.getIntegerValueField(.mouseEventNumber) != number { wrong.append(number) }
    } while number != Int64(Int16.max) && wrong.isEmpty
    #expect(wrong.isEmpty && MacEventListener.number(after: number) == 1)
}

/// The Debug log names where a step was refused. It must not say where the person points or which button they use.
@Test("A refused step records where it was refused, and no point, button or number")
func refusedStepRecordsWhereItWasRefusedAndNothingPrivate() {
    var notes: [MacPointerEarlyRefusal] = []
    func expectRefusal(_ output: MacPointerEffectOutput, _ expected: MacPointerEarlyRefusal) {
        let note = output.lastEarlyRefusalForTests
        #expect(note == expected)
        if let note { notes.append(note) }
    }

    // Before there is an event: the permission is gone.
    let revoked = pointerOutput(authority: { pointerAuthority(hasPermission: false) })
    #expect(revoked.dragStep(.buttonDown, nativeDragOwner()) == .failedBeforePosting)
    expectRefusal(revoked, MacPointerEarlyRefusal(step: "drag down", stage: .authority))

    // macOS does not permit the event.
    let refusing = FakeMouse(), refused = pointerOutput(refusing)
    refusing.permitsPlannedEvents.value = false
    #expect(refused.dragStep(.buttonDown, nativeDragOwner()) == .failedBeforePosting)
    expectRefusal(refused, MacPointerEarlyRefusal(step: "drag down", stage: .finalCheck))

    // A drag already holds the output.
    let held = pointerOutput(), owner = nativeDragOwner()
    #expect(held.dragStep(.buttonDown, owner) == .posted)
    #expect(held.lastEarlyRefusalForTests == nil)
    #expect(held.step(.move(to: nativePointerTarget)) == .failedBeforePosting)
    expectRefusal(held, MacPointerEarlyRefusal(step: "move", stage: .reservation))

    #expect(notes.count == 3)
    for note in notes {
        let namesANumber = note.description.contains { $0.isNumber }
        #expect(!namesANumber, "\(note)")
        #expect(note.description.hasPrefix("\(note.step) refused before posting at \(note.stage.rawValue)"))
    }
}
