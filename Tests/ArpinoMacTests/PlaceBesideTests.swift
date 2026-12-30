import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// The places beside a control in a page of Chromium. After a hit there, Chromium must name something else at the
/// control too, and it must never have to guess.
struct PlaceBesideTests {
    private static let place = DesktopRect(x: 300, y: 300, width: 200, height: 20)

    private let app = FakeTargetApp.withButtons(0)
    private let page: Int

    init() {
        app.isFromChromium = true
        page = app.add("AXWebArea")
    }

    /// The best ones come first.
    ///
    /// - Parameter change: Happens after the labels have come.
    private func places(beside number: Int, after change: () -> Void = {}) throws -> [PlaceBeside] {
        let found = try app.labels(), control = try #require(found.control(number))
        change()
        let hitTest = ControlHitTest(questions: app.questions(), window: found.window)
        let wayUp = Array(hitTest.questions.wayUp(from: control.element, control.facts))
        // Around the page, there is only the window.
        return PlaceBeside.all(
            around: control.points[0], of: control, in: wayUp.dropLast(), known: found.pageContent, hitTest)
    }

    /// At its right and at its lower edge, a page can have a scroll bar.
    @Test("The places lie at the edges of the page, then of everything in it around a button, and at last close to it")
    func order() throws {
        let frame = DesktopRect(x: 200, y: 290, width: 600, height: 40), bar = app.add(kAXGroupRole, frame, in: page)
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: bar))
        #expect(places.map(\.point) == ([
            (400, 102), (400, 1_080), (102, 310), (1_680, 310), (400, 292), (400, 328), (202, 310), (798, 310),
            (400, 295), (400, 325), (295, 310), (505, 310),
        ] as [(Double, Double)]).map { DesktopPoint(x: $0, y: $1) })
        for place in places {
            #expect(place.expected == [FakeTargetApp.token(frame.contains(place.point) ? bar : page)])
        }
    }

    @Test("The page finds the smallest thing at a place. If several have the same size, it can be each of them")
    func smallest() throws {
        let boxes = [app.add(in: page), app.add(in: page)], frame = DesktopRect(x: 200, y: 290, width: 600, height: 40)
        let bar = app.add(kAXGroupRole, frame, in: boxes[1])
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: bar))
        #expect(places.contains { frame.contains($0.point) } && places.contains { !frame.contains($0.point) })
        // The edges of the boxes are those of the page.
        #expect(Set(places.map(\.point)).count == places.count)
        for place in places {
            #expect(place.expected == Set((frame.contains(place.point) ? [bar] : boxes).map(FakeTargetApp.token)))
        }
    }

    @Test("If the button has become larger since the labels came, the places lie beside it as it is now")
    func largerButton() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page)
        let frame = DesktopRect(x: 290, y: 290, width: 220, height: 40)
        let places = try places(beside: button) { app.elements[button]?.frame = frame }.map(\.point)
        #expect(!places.isEmpty && !places.contains(where: frame.contains))
    }

    @Test("No place lies on something else, because then Chromium could only guess what is at the button")
    func neighbor() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page)
        app.add("AXLink", DesktopRect(x: 503, y: 300, width: 100, height: 20), in: page)
        let places = try places(beside: button).map(\.point)
        #expect(!places.contains(DesktopPoint(x: 505, y: 310)) && places.contains(DesktopPoint(x: 1_680, y: 310)))
    }

    /// If Chromium names such a thing at the button, nobody can tell whether that comes from the place beside it.
    @Test("The places on something that could cover the button come last")
    func somethingBelow() throws {
        let checkbox = DesktopRect(x: 390, y: 290, width: 200, height: 40)
        app.add(kAXCheckBoxRole, checkbox, in: page)
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: page)).map(\.point)
        #expect(places.count == 8)
        #expect(places.dropFirst(5).allSatisfy(checkbox.contains))
        #expect(!places.prefix(5).contains(where: checkbox.contains))
    }

    @Test("The places in a menu entry around a button count as worse, because the page can keep a hit there for itself",
          arguments: [(kAXMenuItemRole, true), (kAXGroupRole, false)])
    func entry(role: String, isWorse: Bool) throws {
        let menu = app.add(kAXMenuRole, DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page)
        let frame = DesktopRect(x: 200, y: 290, width: 600, height: 40), entry = app.add(role, frame, in: menu)
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: entry))
        let numbers = Set(places.filter { frame.contains($0.point) }.map(\.obstacles))
        #expect(numbers == [isWorse ? 1 : 0])
        #expect(places.filter { !frame.contains($0.point) }.map(\.obstacles) == Array(repeating: 0, count: 6))
    }

    /// Chromium names the player at each of its buttons. A page has groups with a slider too.
    @Test("A place beside a button of a player lies beside the whole player", arguments: [true, false])
    func buttonOfAPlayer(isPlayer: Bool) throws {
        let frame = DesktopRect(x: 200, y: 200, width: 600, height: 400)
        let time = DesktopRect(x: 220, y: 570, width: 560, height: 20)
        let group = app.addPlayer(frame, in: page, time: time).player
        if !isPlayer { app.elements[group]?.settable = [] }
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: group)
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: bar)).map(\.point)
        #expect(!places.isEmpty && places.contains(where: frame.contains) == !isPlayer)
    }

    @Test("A place beside a part of a date lies beside the whole date")
    func partOfADate() throws {
        let date = app.add(kAXDateFieldRole, Self.place, in: page), group = app.add(in: date)
        let part = app.add(kAXIncrementorRole, DesktopRect(x: 320, y: 302, width: 20, height: 16), in: group)
        let places = try places(beside: part).map(\.point)
        #expect(!places.isEmpty && !places.contains(where: Self.place.contains))
    }

    /// This list box has room for more options.
    @Test("A place beside an option of a list box lies beside the whole list box", arguments: [true, false])
    func option(isListBox: Bool) throws {
        let (list, options) = app.addListBox(
            DesktopRect(x: 299, y: 279, width: 202, height: 62), in: app.add(in: page), textWidth: 40)
        let frame = DesktopRect(x: 299, y: 279, width: 202, height: 102)
        app.elements[list]?.frame = frame
        if !isListBox { app.elements[list]?.reactsToClick = false }
        let places = try places(beside: options[1]).map(\.point)
        #expect(!places.isEmpty && places.contains(where: frame.contains) == !isListBox)
    }

    /// This page is wider and longer than the window. And the bar around the button begins outside of the page.
    @Test("All places lie in the part of the page that is in view")
    func longPage() throws {
        app.elements[page]?.frame = DesktopRect(x: 150, y: -500, width: 1_600, height: 3_000)
        let bar = app.add(kAXGroupRole, DesktopRect(x: 110, y: 290, width: 700, height: 40), in: page)
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: bar)).map(\.point)
        #expect(places.map(\.x).min() == 152 && places.map(\.x).max() == 1_680)
        #expect(places.map(\.y).min() == 102 && places.map(\.y).max() == 1_080)
        #expect(!places.contains { $0.x == 112 })
    }

    /// The page around it answers earlier, so nobody could tell which of the answers is newer. And only a part of the
    /// inner page is in view, because the other one ends below the top of the window.
    @Test("If a page lies in another one, all places beside a button lie in the page of the button")
    func pageInAPage() throws {
        app.elements[page]?.frame = DesktopRect(x: 100, y: 140, width: 1_600, height: 960)
        let frame = DesktopRect(x: 250, y: -200, width: 500, height: 3_000)
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 150, width: 700, height: 900), in: page)
        let innerPage = app.add("AXWebArea", frame, in: app.add(kAXGroupRole, frame, in: bar))
        let places = try places(beside: app.add(kAXButtonRole, Self.place, in: innerPage))
        #expect(places.map(\.point) == ([
            (400, 142), (400, 1_080), (252, 310), (730, 310), (400, 295), (400, 325), (295, 310), (505, 310),
        ] as [(Double, Double)]).map { DesktopPoint(x: $0, y: $1) })
        #expect(places.allSatisfy { $0.expected == [FakeTargetApp.token(innerPage)] && $0.obstacles == 0 })
    }
}
