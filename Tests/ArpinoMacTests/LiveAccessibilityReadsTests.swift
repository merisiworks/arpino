import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// How Arpino reads the answers of other apps. An app can answer with a value of any type, or with none.
struct LiveAccessibilityReadsTests {
    private typealias Reads = LiveAccessibilityReads

    // These elements stand for processes that macOS never makes. Nothing is asked.
    private let app = AXUIElementCreateApplication(1_000_000)
    private let otherApp = AXUIElementCreateApplication(1_000_001)

    private func point(_ x: Double, _ y: Double) -> CFTypeRef? {
        var point = CGPoint(x: x, y: y)
        return AXValueCreate(.cgPoint, &point)
    }

    private func size(_ width: Double, _ height: Double) -> CFTypeRef? {
        var size = CGSize(width: width, height: height)
        return AXValueCreate(.cgSize, &size)
    }

    /// The time limit of such a question counts for all of them, so they come one after the other.
    @Test("A question about the screen waits for its turn, but only as long as it has time")
    func turnOfAQuestion() throws {
        let turn = PausePoint()
        let first = onAnotherThread {
            Reads.askingScreen(until: .now() + 10) { _ in
                turn.stop()
                return 1
            }
        }
        #expect(turn.waitUntilReached())
        #expect(Reads.askingScreen(until: .now() + 0.05) { _ in 2 } == nil)
        turn.resume()
        #expect(try first.first() == 1)
        #expect(Reads.askingScreen(until: .now()) { _ in 3 } == nil, "its time is over")
        #expect(Reads.askingScreen(until: .now() + 10) { _ in 4 } == 4)
    }

    @Test("A value of the wrong type is no value")
    func wrongTypes() {
        let text = "true" as CFString, number = 1 as CFNumber, yes = kCFBooleanTrue as CFTypeRef
        #expect(Reads.string(text) == "true" && Reads.string(yes) == nil && Reads.string(nil) == nil)
        #expect(Reads.boolean(yes) == true && Reads.boolean(kCFBooleanFalse) == false)
        #expect(Reads.boolean(number) == nil && Reads.boolean(text) == nil)
        #expect(Reads.element(app) == app && Reads.element(text) == nil)
        #expect(Reads.elements([] as CFArray) == [] && Reads.elements(app) == nil)
        #expect(Reads.elements([app, text, otherApp] as CFArray) == [app, otherApp])
    }

    @Test("A search in a page gives the elements in view, also while VoiceOver runs and each one comes in a dictionary")
    func searchResults() {
        let wrapped = [app, otherApp].map { ["AXSearchResultElement": $0] as CFDictionary }
        #expect(Reads.searchResults([app, otherApp] as CFArray) == [app, otherApp])
        #expect(Reads.searchResults(wrapped as CFArray) == [app, otherApp])
        #expect(Reads.searchResults([app, wrapped[1]] as CFArray) == [app, otherApp])
        #expect(Reads.searchResults([] as CFArray) == [], "nothing is in view")
        // With something else among them, the page counts as one that does not know the search.
        for unknown in ["AXButton" as CFString, ["AXButton": otherApp] as CFDictionary, NSNull()] as [CFTypeRef] {
            #expect(Reads.searchResults([app, unknown] as CFArray) == nil)
        }
        #expect(Reads.searchResults(app) == nil && Reads.searchResults(nil) == nil)
    }

    @Test("A frame needs a position and a size that can be on a screen")
    func frame() {
        let position = point(1, 2), extent = size(3, 4)
        #expect(Reads.frame(position, extent) == DesktopRect(x: 1, y: 2, width: 3, height: 4))
        #expect(Reads.frame(extent, position) == nil && Reads.frame(position, nil) == nil)
        #expect(Reads.frame("1" as CFString, extent) == nil)
        for extent in [size(0, 4), size(3, -1), size(.nan, 4), size(.infinity, 4)] {
            #expect(Reads.frame(position, extent) == nil)
        }
    }

    /// An empty element covers nothing. But one that does not tell its place can be anywhere.
    @Test("An element with a size of zero has a known place, but no frame")
    func place() {
        let position = point(1, 2)
        #expect(Reads.place(position, size(3, 4)) == DesktopRect(x: 1, y: 2, width: 3, height: 4))
        #expect(Reads.place(position, size(0, 0)) == DesktopRect(x: 1, y: 2, width: 0, height: 0))
        for extent in [nil, position, size(.nan, 4), size(3, .infinity)] {
            #expect(Reads.place(position, extent) == nil)
        }
        for position in [nil, size(1, 2), point(.infinity, 2), point(1, .nan)] {
            #expect(Reads.place(position, size(3, 4)) == nil)
        }
    }

    @Test("The end of an empty line has a place too, although it has no width")
    func letter() {
        func letter(_ width: Double, _ height: Double) -> DesktopRect? {
            var place = CGRect(x: 1, y: 2, width: width, height: height)
            return Reads.letter(at: AXValueCreate(.cgRect, &place))
        }
        #expect(letter(8, 16) == DesktopRect(x: 1, y: 2, width: 8, height: 16))
        #expect(letter(0, 16) == DesktopRect(x: 1, y: 2, width: 1, height: 16))
        #expect(letter(8, 0) == nil && letter(8, .nan) == nil && Reads.letter(at: size(8, 16)) == nil)
    }

    @Test("The number of letters counts only if the element is still a text, and if it shows its beginning")
    func letterCount() {
        func count(_ role: String, _ location: Int, _ length: Int) -> Int? {
            var visible = CFRange(location: location, length: length)
            return Reads.letterCount(role: role as CFString, visible: AXValueCreate(.cfRange, &visible))
        }
        #expect(count(kAXStaticTextRole, 0, 40) == 40 && count(kAXStaticTextRole, 3, 40) == nil)
        #expect(count(kAXTextFieldRole, 0, 40) == nil)
        #expect(count(kAXStaticTextRole, 0, 0) == nil && count(kAXStaticTextRole, 0, -1) == nil)
        #expect(Reads.letterCount(role: kAXStaticTextRole as CFString, visible: size(0, 40)) == nil)
    }

    @Test("The position of a slider needs three numbers that make sense, and the element must still be a slider",
          arguments: [
        (5, 0, 10, 0.5), (-10, -10, 30, 0), (30, -10, 30, 1),
        (11, 0, 10, nil), (-1, 0, 10, nil),
        // Chrome says that every slider goes from 0 to 0.
        (0, 0, 0, nil), (5, 0, 0, nil), (.nan, 0, 10, nil), (5, 0, .infinity, 0), (.infinity, 0, .infinity, nil),
    ] as [(Double, Double, Double, Double?)])
    func position(value: Double, least: Double, most: Double, position: Double?) {
        let value = value as CFNumber, least = least as CFNumber, most = most as CFNumber
        let slider = kAXSliderRole as CFString
        #expect(Reads.position(role: slider, value: value, from: least, to: most) == position)
        #expect(Reads.position(role: slider, value: "5" as CFString, from: least, to: most) == nil)
        #expect(Reads.position(role: slider, value: value, from: nil, to: most) == nil)
        #expect(Reads.position(role: slider, value: value, from: least, to: kCFBooleanTrue) == nil)
        for role in [kAXTextFieldRole as CFString, nil] {
            #expect(Reads.position(role: role, value: value, from: least, to: most) == nil)
        }
    }

    @Test("The title and the description of an element are its names, but only if it still has its role")
    func names() {
        let button = kAXButtonRole as CFString, title = "Save" as CFString, description = "Save all" as CFString
        func names(_ role: CFTypeRef?, _ title: CFTypeRef?, _ description: CFTypeRef?) -> [String] {
            Reads.names(role: role, title: title, description: description, of: kAXButtonRole)
        }
        #expect(names(button, title, description) == ["Save", "Save all"])
        #expect(names(button, nil, description) == ["Save all"] && names(button, 1 as CFNumber, nil) == [])
        for role in [kAXTextFieldRole as CFString, nil] { #expect(names(role, title, description) == []) }
    }

    @Test("An error or a null in the place of a value means that there is no value")
    func missingValues() throws {
        var error = AXError.noValue
        #expect(Reads.isMissing(try #require(AXValueCreate(.axError, &error))))
        #expect(Reads.isMissing(kCFNull))
        #expect(!Reads.isMissing(try #require(point(1, 2))) && !Reads.isMissing("" as CFString))
    }
}
