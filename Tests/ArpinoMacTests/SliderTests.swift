import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// A click on a slider sets it to that place. Only on its knob, a click changes nothing, and a drag begins there.
@Suite("Sliders")
struct SliderTests {
    /// Its middle is at (600, 310).
    private static let track = DesktopRect(x: 400, y: 300, width: 400, height: 20)

    private let app = FakeTargetApp.withButtons(0)

    private func addSlider(_ frame: DesktopRect = track, knob: DesktopRect? = nil, in parent: Int = 1) -> Int {
        let slider = app.add(kAXSliderRole, frame, in: parent)
        if let knob { app.add(kAXValueIndicatorRole, knob, in: slider) }
        return slider
    }

    // MARK: Quick Mode

    @Test("The label of a slider stands on its knob, and the click goes there")
    func knob() throws {
        let slider = addSlider(knob: DesktopRect(x: 480, y: 302, width: 20, height: 16))
        let found = try app.labels()
        #expect(found.numbers == [slider] && found.isComplete)
        #expect(found.control(slider)?.points == [DesktopPoint(x: 490, y: 310)])
        #expect(found.control(slider)?.labelEnd == nil)
        #expect(app.look(at: slider, in: found) == .isThere)
        #expect(app.asked(.position).isEmpty)
    }

    @Test("Firefox tells only how far the knob has gone. If nobody knows that, the click goes to the middle",
          arguments: [
        (track, 0, 408, 310), (track, 0.25, 504, 310), (track, 1, 792, 310), (track, nil, 600, 310),
        // The bar under a video is lower than a knob.
        (DesktopRect(x: 400, y: 300, width: 400, height: 6), 0, 403, 303),
        // Such a slider can begin at the upper or at the lower end.
        (DesktopRect(x: 400, y: 300, width: 20, height: 100), 0.25, 410, 350),
    ] as [(DesktopRect, Double?, Double, Double)])
    func position(track: DesktopRect, position: Double?, x: Double, y: Double) throws {
        let slider = addSlider(track, in: app.add("AXWebArea"))
        app.elements[slider]?.position = position
        #expect(try app.labels().control(slider)?.points == [DesktopPoint(x: x, y: y)])
    }

    @Test("Some sliders of macOS have their title in the frame. The knob lies at its lower edge", arguments: [
        (34.0, 326.0), (14, 307),
    ])
    func titleInTheFrame(height: Double, y: Double) throws {
        let slider = addSlider(DesktopRect(x: 400, y: 300, width: 400, height: height))
        app.elements[slider]?.position = 0.5
        #expect(try app.labels().control(slider)?.points == [DesktopPoint(x: 600, y: y)])
    }

    @Test("If the knob is not in view, the click goes to the middle of the part that is")
    func knobOutOfView() throws {
        // The window ends at 1,700.
        let slider = addSlider(
            DesktopRect(x: 1_500, y: 300, width: 400, height: 20),
            knob: DesktopRect(x: 1_800, y: 302, width: 20, height: 16))
        #expect(try app.labels().point(of: slider) == DesktopPoint(x: 1_600, y: 310))
    }

    @Test("A slider belongs to the area with its knob")
    func area() throws {
        let slider = addSlider(knob: DesktopRect(x: 480, y: 302, width: 20, height: 16))
        #expect(try app.labels(in: DesktopRect(x: 400, y: 200, width: 150, height: 200)).numbers == [slider])
        #expect(try app.labels(in: DesktopRect(x: 550, y: 200, width: 150, height: 200)).numbers == [])
    }

    @Test("If something covers the knob, the slider has no label. Every other place would change its value")
    func coveredKnob() throws {
        _ = addSlider(knob: DesktopRect(x: 480, y: 302, width: 20, height: 16))
        app.add(kAXGroupRole, DesktopRect(x: 470, y: 290, width: 40, height: 40))
        let found = try app.labels()
        #expect(found.numbers == [] && found.hasCoveredControl)
    }

    /// The app tells where its knob begins and ends, or only how far it has gone. Then the knob has 384 points for its
    /// way, and 4 points beside its middle are certain.
    @Test("If the knob has moved, there is no click, because that would set another value. The pointer can go there",
          arguments: [
        (true, 9.0, true), (true, 11, false), (true, 200, false), (true, nil, false),
        (false, 3, true), (false, 5, false), (false, 200, false), (false, nil, false),
    ] as [(Bool, Double?, Bool)])
    func knobHasMoved(isNamed: Bool, distance: Double?, isReached: Bool) throws {
        let slider = addSlider(knob: isNamed ? DesktopRect(x: 480, y: 302, width: 20, height: 16) : nil)
        app.elements[slider]?.position = 0.25
        let found = try app.labels()
        #expect(app.look(at: slider, in: found, .beforeThePress) == .isThere)
        if isNamed {
            app.elements[slider + 1]?.frame = distance.map {
                DesktopRect(x: 480 + $0, y: 302, width: 20, height: 16)
            }
        } else {
            app.elements[slider]?.position = distance.map { 0.25 + $0 / 384 }
        }
        #expect(app.look(at: slider, in: found, .beforeThePress) == (isReached ? .isThere : .hasChanged))
        #expect(app.look(at: slider, in: found, .beforeTheMove) == .isThere)
    }

    /// In Free Mode, the pointer can be a little beside the middle of the knob.
    @Test("Before the press, the knob must be at the place where the button goes down", arguments: [
        (20.0, 480.0, true), (20, 499, true), (20, 479, false), (20, 500, false),
        (6, 487, true), (6, 492, true), (6, 486, false), (6, 493, false),
    ])
    func placeOfThePress(width: Double, x: Double, isOnTheKnob: Bool) throws {
        let slider = addSlider(knob: DesktopRect(x: 490 - width / 2, y: 302, width: width, height: 16))
        let found = try app.labels()
        let answer = app.look(at: slider, in: found, .beforeThePress, place: DesktopPoint(x: x, y: 310))
        #expect(answer == (isOnTheKnob ? .isThere : .hasChanged))
    }

    /// Nobody tells how wide the knob is, but it is not wider than the slider is high.
    @Test("On a low slider that does not name its knob, less than 4 points beside its middle are certain",
          arguments: [(498.0, true), (500, true), (497, false), (501, false)])
    func lowSlider(x: Double, isOnTheKnob: Bool) throws {
        let slider = addSlider(DesktopRect(x: 400, y: 300, width: 400, height: 6), in: app.add("AXWebArea"))
        app.elements[slider]?.position = 0.243
        let found = try app.labels()
        #expect(found.point(of: slider) == DesktopPoint(x: 499, y: 303))
        let answer = app.look(at: slider, in: found, .beforeThePress, place: DesktopPoint(x: x, y: 303))
        #expect(answer == (isOnTheKnob ? .isThere : .hasChanged))
    }

    /// The click goes to a whole point, and that is beside the middle of the knob here.
    @Test("A slider that is as thin as a line gets its click")
    func line() throws {
        let slider = addSlider(DesktopRect(x: 400, y: 300, width: 400, height: 1), in: app.add("AXWebArea"))
        app.elements[slider]?.position = 0.243
        let found = try app.labels()
        #expect(found.point(of: slider)?.x == 497)
        #expect(app.look(at: slider, in: found) == .isThere)
    }

    /// Chrome does not tell the range of a slider, for example.
    @Test("If nobody knows where the knob is, the click goes to the middle all the same")
    func unknownKnob() throws {
        let slider = addSlider(), found = try app.labels()
        #expect(found.point(of: slider) == DesktopPoint(x: 600, y: 310))
        #expect(app.look(at: slider, in: found, .beforeThePress) == .isThere)
    }

    // MARK: Guided selection

    @Test("In a cell of the grid, the click goes to the knob, or near the chosen point if the knob lies elsewhere",
          arguments: [GuidedTargetQueryKind.wholeCell, .manual, .automatic], [(490, 490), (700, 450)])
    func suggestion(kind: GuidedTargetQueryKind, _ place: (knob: Double, click: Double)) throws {
        let slider = addSlider(knob: DesktopRect(x: place.knob - 10, y: 302, width: 20, height: 16))
        let cell = DesktopRect(x: 400, y: 260, width: 100, height: 100)
        let found = try app.suggestions(kind, at: DesktopPoint(x: 450, y: 315), in: cell)
        #expect(found.numbers == [slider])
        #expect(found.control(slider)?.points == [DesktopPoint(x: place.click, y: place.knob == 490 ? 310 : 315)])
        // Beside the knob, a click sets the slider to that place anyway.
        app.elements[slider + 1]?.frame = DesktopRect(x: 600, y: 302, width: 20, height: 16)
        let answer = app.look(at: slider, in: found, .beforeThePress)
        #expect(answer == (place.knob == 490 ? .hasChanged : .isThere))
    }
}
