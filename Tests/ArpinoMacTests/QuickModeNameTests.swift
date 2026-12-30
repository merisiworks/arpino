import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// The names by which a person can search for a control in Quick Mode.
///
/// A name is text from another app, and it could be a part of a password. So no name is read while a password field or
/// another secure input is active. That can begin at any moment, also during a message.
struct QuickModeNameTests {
    /// Secure input that a test begins. It can end as soon as somebody has seen it once.
    private final class SecureInput: Sendable {
        private let looksLeft = Locked(0)

        func begin(endsAtOnce: Bool = false) { looksLeft.value = endsAtOnce ? 1 : .max }

        func isActive() -> Bool {
            looksLeft.update { left in
                defer { left = max(left - 1, 0) }
                return left > 0
            }
        }
    }

    private let secureInput = SecureInput()

    /// Two buttons, "Save" and "Cancel". They are the elements 2 and 3.
    private func appWithNames() -> FakeTargetApp {
        let app = FakeTargetApp.withButtons(2)
        app.elements[2]?.title = "Save"
        app.elements[3]?.title = "Cancel"
        app.secureInput = secureInput.isActive
        return app
    }

    /// The names that a search reads.
    private func names(in app: FakeTargetApp) throws -> [Int: String] {
        let found = try app.labels()
        return Dictionary(uniqueKeysWithValues: zip(found.numbers, found.controls).compactMap { number, control in
            control.name.map { (number, $0) }
        })
    }

    // MARK: Which names

    @Test("Nobody asks for the name of a field, a row, a menu item or a slider", arguments: [
        (kAXButtonRole, true), (kAXCheckBoxRole, true), (kAXRadioButtonRole, true), ("AXLink", true),
        (kAXPopUpButtonRole, true), (kAXMenuButtonRole, true), (kAXTextFieldRole, false), (kAXTextAreaRole, false),
        (kAXRowRole, false), (kAXImageRole, false), (kAXMenuItemRole, false), (kAXSliderRole, false),
    ])
    func namedKinds(role: String, isNamed: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        let place = DesktopRect(x: 300, y: 300, width: 40, height: 24)
        let control = app.add(role, place, title: "Save", reactsToClick: true)
        #expect(try names(in: app) == (isNamed ? [control: "Save"] : [:]))
        #expect(app.asked(.name) == (isNamed ? [control] : []))
    }

    private static let longestName = String(repeating: "x", count: 1_000)

    @Test("The first of the title and the description that has a text is the name", arguments: [
        ("Save", "Keep the file", "Save"), (nil, "Share", "Share"), ("  Save \n", nil, "Save"),
        ("  ", "Share", "Share"), ("", nil, nil), (nil, nil, nil), (longestName, "Share", longestName),
    ] as [(String?, String?, String?)])
    func names(title: String?, help: String?, name: String?) throws {
        let app = FakeTargetApp.withButtons(1)
        app.elements[2]?.title = title
        app.elements[2]?.help = help
        let found = try app.labels()
        #expect(found.controls.map(\.name) == [name] && found.hasAllNames)
    }

    @Test("A name that is too long to keep is a missing name, also if there is a description",
          arguments: [longestName + "x", "e" + String(repeating: "\u{301}", count: 1_000)])
    func tooLongName(title: String) throws {
        let app = appWithNames()
        app.elements[2]?.title = title
        app.elements[2]?.help = "Share"
        let found = try app.labels()
        #expect(found.controls.map(\.name) == [nil, "Cancel"] && !found.hasAllNames)
    }

    @Test("If the app makes a text field of a button after the search, the text counts as no name")
    func otherRole() throws {
        let app = appWithNames()
        app.onMessage = { if $1.question == .name { $0.elements[2]?.role = kAXTextFieldRole } }
        #expect(try names(in: app) == [3: "Cancel"])
    }

    /// Visual Studio Code does this right after its window has opened.
    @Test("If the app does not answer for one name, only this name is missing")
    func missingName() throws {
        let app = appWithNames()
        #expect(try app.labels().hasAllNames)
        app.onMessage = { if $1.question == .name, $1.element == 2 { $0.elements[2] = nil } }
        let found = try app.labels()
        #expect(found.controls.map(\.name) == [nil, "Cancel"] && !found.hasAllNames)
    }

    @Test("If the app hangs just when it is asked for the names, the labels wait for them no longer than 250 ms")
    func appThatHangs() throws {
        let app = FakeTargetApp.withButtons(20), time = try app.time { _ = try app.labels() }
        app.onMessage = { if $1.question == .name { $0.clock.advance(by: $1.timeout) } }
        var found: FoundControls?
        let longer = try app.time { found = try app.labels() }
        #expect(found?.controls.count == 20 && found?.isComplete == true && found?.hasAllNames == false)
        #expect(longer > time && longer <= time + 250 * FakeTargetApp.millisecond)
        #expect(app.messages.last?.question != .name, "the window is still checked at the end")
    }

    // MARK: Secure input during a search

    @Test("While secure input is active, the search ends before it reads a name")
    func secureInputIsActive() {
        let app = appWithNames()
        secureInput.begin()
        #expect(throws: SearchFailure.typingIsProtected) { try app.labels() }
        #expect(app.asked(.name).isEmpty)
    }

    @Test("If secure input begins while a name is read, the search ends without any name, also if it is over at once",
          arguments: [1, 2], [false, true])
    func secureInputBegins(atName name: Int, endsAtOnce: Bool) {
        let app = appWithNames()
        app.onMessage = { [secureInput] app, message in
            if message.question == .name, app.asked(.name).count == name { secureInput.begin(endsAtOnce: endsAtOnce) }
        }
        #expect(throws: SearchFailure.typingIsProtected) { try app.labels() }
        #expect(app.asked(.name).count == name, "no other name is read")
    }

    @Test("What arrives after the begin of secure input is not even turned into text",
          arguments: [nil, "copy", "strings"])
    func nameArrivesTooLate(begin: String?) {
        var isActive = begin == nil, steps: [String] = []
        let uses = Collector<Void>()
        func step(_ name: String) {
            steps.append(name)
            if name == begin { isActive = true }
        }
        let name = QuickModeSearch.$nameUseObserver.withValue({ uses.append(()) }) {
            ControlName.read(
                secureInputIsActive: { isActive },
                copy: { () -> String? in step("copy"); return "Save" },
                strings: { step("strings"); return [$0] })
        }
        #expect(name == .protected && uses.values.isEmpty)
        #expect(steps == (begin == nil ? [] : begin == "copy" ? ["copy"] : ["copy", "strings"]))
    }

    // MARK: Before the pointer goes there

    /// "Save" and "Cancel", and a button without a name.
    private func appWithNamelessButton() -> (app: FakeTargetApp, nameless: Int) {
        let app = appWithNames()
        return (app, app.add(kAXButtonRole, DesktopRect(x: 300, y: 300, width: 40, height: 24)))
    }

    @Test("A control with a name must still have the same name",
          arguments: ["Delete", nil, "Save as", String(repeating: "x", count: 81)])
    func otherName(_ title: String?) throws {
        let (app, nameless) = appWithNamelessButton(), found = try app.labels()
        #expect(app.look(at: 2, in: found, .beforeTheMove) == .isThere)
        app.elements[2]?.title = title
        app.elements[nameless]?.title = "New"
        #expect(app.look(at: 2, in: found, .beforeTheMove) == .hasChanged)
        #expect(app.look(at: nameless, in: found, .beforeTheMove) == .isThere, "it had none to compare")
    }

    @Test("Secure input ends the click on a control with a name, and its name is not asked for",
          arguments: [false, true])
    func secureInputBeforeTheMove(beginsDuringTheLook: Bool) throws {
        let (app, nameless) = appWithNamelessButton(), found = try app.labels(), names = app.asked(.name)
        if beginsDuringTheLook {
            app.onMessage = { [secureInput] _, _ in secureInput.begin() }
        } else {
            secureInput.begin()
        }
        #expect(app.look(at: 2, in: found, .beforeTheMove) == .hasChanged)
        #expect(app.asked(.name) == names)
        #expect(app.look(at: nameless, in: found, .beforeTheMove) == .isThere, "it does not matter without a name")
    }
}
