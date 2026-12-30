import Testing
@testable import ArpinoCore

/// A plan is a finite list of events, and every press in it has its release.
@Suite("What a click, a move and a scroll consist of")
struct PointerPlanTests {
    // MARK: The events

    @Test("A click moves to its target first. Each click of its count is a press and a release",
          arguments: PointerButton.allCases, PointerClickCount.allCases)
    func click(button: PointerButton, count: PointerClickCount) {
        let plan = PointerEffectPlan.moveAndClick(target: .somewhere, button: button, count: count)
        #expect(plan.primitives.first == .move(to: .somewhere))
        #expect(plan.primitives.dropFirst().elementsEqual(
            (1...count.rawValue).flatMap { _ in [PointerEffectPrimitive.buttonDown(button), .buttonUp(button)] }))
    }

    @Test("A click where the pointer is does not move it", arguments: PointerButton.allCases)
    func clickAtThePointer(button: PointerButton) {
        #expect(PointerEffectPlan.click(button: button).primitives == [.buttonDown(button), .buttonUp(button)])
    }

    @Test("A move and a scroll are one event. A scroll by lines is another event than a scroll by pixels")
    func moveAndScroll() {
        let pixels = PointerPixelScrollDelta(horizontal: -3, vertical: 4)
        let lines = PointerLineScrollDelta(horizontal: -3, vertical: 4)
        #expect(PointerEffectPlan.moveOnly(target: .somewhere).primitives == [.move(to: .somewhere)])
        #expect(PointerEffectPlan.scrollOnly(pixels).primitives == [.scroll(pixels)])
        #expect(PointerEffectPlan.lineScrollOnly(lines).primitives == [.lineScroll(lines)])
    }

    @Test("The action that the person has chosen becomes a move, or a click with its button and count")
    func chosenAction() {
        #expect(PointerEffectPlan(.move, at: .somewhere) == .moveOnly(target: .somewhere))
        #expect(PointerEffectPlan(.click(.middle, .three), at: .somewhere)
            == .moveAndClick(target: .somewhere, button: .middle, count: .three))
    }

    // MARK: What the kernel posts

    @Test("The kernel posts exactly the events of a plan, once, and says that all of them have arrived", arguments: [
        PointerEffectPlan.moveOnly(target: .somewhere), .click(), .click(button: .back),
        .moveAndClick(target: .somewhere, button: .secondary, count: .two),
        .moveAndClick(target: .somewhere, count: .three),
        .scrollOnly(PointerPixelScrollDelta(horizontal: 0, vertical: -3)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: 0, vertical: -3)),
    ])
    func posted(plan: PointerEffectPlan) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        let request = session.request(plan)
        #expect(try session.start(request).first()
            == PointerEffectAcknowledgement(
                request: request, outcome: .committed, presses: pointer.primitives.filter { $0.isPress }.count))
        #expect(pointer.primitives == plan.primitives && pointer.heldButtons.isEmpty)
    }

    @Test("The kernel refuses a plan with a number that it cannot use, and closes the mode", arguments: [
        PointerEffectPlan.moveOnly(target: DesktopPoint(x: .infinity, y: 1)),
        .moveAndClick(target: DesktopPoint(x: 1, y: .nan)),
        .scrollOnly(PointerPixelScrollDelta(horizontal: 0, vertical: 0)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: 0, vertical: 0)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: 101, vertical: 0)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: 100, vertical: -101)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: .min, vertical: 1)),
        .scrollOnly(PointerPixelScrollDelta(horizontal: 0, vertical: 101)),
    ])
    func impossible(plan: PointerEffectPlan) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        #expect(!session.kernel.armPointerEffect(session.request(plan)))
        #expect(!session.kernel.hasOpenMode() && pointer.events.isEmpty)
    }

    @Test("One scroll goes up to 100 lines or pixels each way", arguments: [
        PointerEffectPlan.lineScrollOnly(PointerLineScrollDelta(horizontal: 100, vertical: -100)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: -100, vertical: 0)),
        .lineScrollOnly(PointerLineScrollDelta(horizontal: 0, vertical: 100)),
        .scrollOnly(PointerPixelScrollDelta(horizontal: 100, vertical: -100)),
        .scrollOnly(PointerPixelScrollDelta(horizontal: -100, vertical: 0)),
    ])
    func scrollLimits(plan: PointerEffectPlan) throws {
        let pointer = FakePointer()
        #expect(try KernelSession(output: pointer, freeMode: true).perform(plan).isComplete)
        #expect(pointer.primitives == plan.primitives)
    }
}
