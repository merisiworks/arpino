import ApplicationServices
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// Guided selection from the keys to the click.
///
/// The person opens the grid and chooses a point with three keys. Arpino offers a control in the small cell around it,
/// and Space clicks there. These tests put the runtime, the safety kernel and the provider together as the app does.
/// They play what is around them: the app in front, the overlay, the pointer and the clock.
@MainActor
struct GuidedClickTests {
    /// The point that the keys A, Y and H choose.
    private static let chosen = DesktopPoint(x: 1_384, y: 21)
    /// The spot that Arpino offers: the middle of the button.
    private static let spot = DesktopPoint(x: 1_390, y: 21)

    /// A person who opens the grid and chooses the point.
    @MainActor
    private final class Person {
        /// The button is element 2.
        let app = FakeTargetApp()
        let stage: RuntimeStage

        init() {
            app.addWindow(DesktopRect(x: 0, y: 0, width: 1_440, height: 900))
            app.add(kAXButtonRole, DesktopRect(x: 1_375, y: 11, width: 30, height: 20))
            stage = RuntimeStage(
                isGuided: true, clock: app.clock,
                guidedTargetProvider: MacGuidedTargetProvider(searcher: ControlSearcher(app)))
        }

        /// Opens the grid and chooses the point. Afterwards the person sees the spot.
        func choosePoint() async throws {
            stage.openGrid()
            stage.tap("A", "Y", "H")
            try #require(await eventually { stage.frame?.guidance?.state == .proposed })
        }
    }

    @Test("Space clicks the spot. Before that, Arpino asks about the button, and then what a click there reaches")
    func click() async throws {
        let person = Person(), app = person.app, stage = person.stage
        try await person.choosePoint()
        let text = try #require(stage.frame?.statusText)
        #expect(text.hasPrefix("Target found · Space to click"))
        #expect(stage.pointer.events.isEmpty)

        let questions = app.messages.count, hitTests = app.hitTests.count, onTheWay = Collector<Int>()
        stage.pointer.once(.posted) {
            onTheWay.append(app.messages.count - questions)
            onTheWay.append(app.hitTests.count - hitTests)
        }
        stage.tap("Space")
        #expect(try #require(onTheWay.values.first) > 0 && onTheWay.values.last == 0)
        #expect(app.hitTests.dropFirst(hitTests).allSatisfy { $0 == Self.spot } && app.hitTests.count > hitTests)
        #expect(stage.pointer.primitives == .click(at: Self.spot) && stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("If the spot has changed, nothing is clicked. Then Space clicks exactly the chosen point")
    func changedSpot() async throws {
        let person = Person(), stage = person.stage
        try await person.choosePoint()
        person.app.move(2, by: 1)
        stage.tap("Space")
        #expect(stage.pointer.events.isEmpty)
        let frame = try #require(stage.frame), questions = person.app.messages.count
        #expect(frame.guidance?.state == .changed)
        #expect(frame.guidance?.proposedPoint == nil)
        #expect(frame.statusText.contains("Space to click the exact spot"))

        // Before that, Space could still be meant for the suggestion.
        stage.advance(by: .milliseconds(400))
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: Self.chosen))
        #expect(person.app.messages.count == questions)
        stage.expectAtRest()
    }

    @Test("Escape while Arpino looks at the spot again ends everything. A good answer after that does not click")
    func escape() async throws {
        let person = Person(), stage = person.stage, look = PausePoint(), hook = Hook()
        try await person.choosePoint()
        person.app.onMessage = { _, _ in hook.pass() }
        hook.once { look.stop() }
        // The stage's own keys would wait for the end of the look.
        stage.runtime.tap("Space")
        #expect(look.waitUntilReached())
        stage.runtime.tap("Escape")
        #expect(stage.frame == nil && stage.phase == .ready)
        look.resume()
        stage.settle()
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("A key for the app in front closes the grid while Space is down. Arpino does not even look at the spot again")
    func keyDuringSpace() async throws {
        let person = Person()
        try await person.choosePoint()
        let questions = person.app.messages.count
        person.stage.press("Space")
        #expect(person.stage.press("F5") == .passThrough)
        person.stage.release("Space")
        #expect(person.app.messages.count == questions && person.stage.pointer.events.isEmpty)
        person.stage.expectAtRest()
    }
}
