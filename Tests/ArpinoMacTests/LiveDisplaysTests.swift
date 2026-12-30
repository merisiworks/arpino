import AppKit
import Testing
@testable import ArpinoCore
@testable import ArpinoMac

// How the displays of a Mac become the snapshot that a grid opens on, when that snapshot has to stay empty, and what a
// change of the displays does.

/// A display as Core Graphics describes it, and its screens in AppKit.
private struct FakeDisplay {
    var id: CGDirectDisplayID
    var bounds: CGRect
    /// AppKit measures upwards from the bottom of the main display.
    var screenFrame: CGRect
    /// The numbers of the screens that AppKit has for it: its ID, once.
    var screenNumbers: [NSNumber?]
    var scale = 1.0
    /// From the upper left corner of its screen.
    var cameraHousing: CGRect?
    var isInMirrorSet = false
    var mirrors: CGDirectDisplayID?

    init(_ id: CGDirectDisplayID, x: CGFloat = 0, y: CGFloat = 0, width: CGFloat = 1_200, height: CGFloat = 900,
         screenY: CGFloat = 0) {
        self.id = id
        bounds = CGRect(x: x, y: y, width: width, height: height)
        screenFrame = CGRect(x: x, y: screenY, width: width, height: height)
        screenNumbers = [NSNumber(value: id)]
    }

    func with(_ change: (inout FakeDisplay) -> Void) -> FakeDisplay {
        var display = self
        change(&display)
        return display
    }
}

/// All displays at one moment, the main one first.
private struct Displays {
    var displays: [FakeDisplay]
    var counting = CGError.success
    var listing = CGError.success
    /// Displays that come after the others have been counted.
    var latecomers: [CGDirectDisplayID] = []

    init(_ displays: FakeDisplay...) { self.displays = displays }

    func with(_ change: (inout Displays) -> Void) -> Displays {
        var displays = self
        change(&displays)
        return displays
    }
}

/// A Mac whose displays can change from one reading to the next.
@MainActor
private final class MacWithDisplays {
    private var moments: [Displays]
    private var now: Displays
    private(set) var readings = 0
    /// What the catalog asked for, in order.
    private(set) var questions: [String] = []

    init(_ moments: Displays...) {
        self.moments = moments
        now = moments[0]
    }

    /// Every reading from now on finds these displays.
    func change(to displays: Displays) { moments = [displays] }

    /// The displays after a snapshot with the number 76, which had another one.
    func snapshot() -> DisplaySnapshot {
        catalog.snapshot(after: DisplaySnapshot(
            generation: 76,
            displays: [DisplayDescriptor(id: 9, frame: DesktopRect(x: 0, y: 0, width: 50, height: 50))]))
    }

    var catalog: LiveDisplayCatalog {
        LiveDisplayCatalog(nativeReads: .init(
            listActiveDisplays: { [self] capacity, displayIDs, count in
                guard let displayIDs else {
                    now = moments[min(readings, moments.count - 1)]
                    readings += 1
                    questions.append("count")
                    count?.pointee = UInt32(now.displays.count)
                    return now.counting
                }
                questions.append("list of at most \(capacity)")
                let listed = (now.displays.map(\.id) + now.latecomers).prefix(Int(capacity))
                for (index, displayID) in listed.enumerated() { displayIDs[index] = displayID }
                count?.pointee = UInt32(listed.count)
                return now.listing
            },
            screens: { [self] in
                questions.append("screens")
                return now.displays.flatMap { display in
                    display.screenNumbers.map { number in
                        .init(displayID: NativeDisplayIDParser.parse(number), frame: display.screenFrame,
                              scaleFactor: display.scale, cameraHousing: display.cameraHousing)
                    }
                }
            },
            display: { [self] displayID in
                questions.append("display \(displayID)")
                let display = now.displays.first { $0.id == displayID }!
                return .init(bounds: display.bounds, isInMirrorSet: display.isInMirrorSet,
                             mirrorsDisplayID: display.mirrors)
            }
        ))
    }

    /// The snapshot has the next number, and nothing else.
    func expectNoDisplays(afterReadings expected: Int, _ reason: String,
                          sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(snapshot() == DisplaySnapshot(generation: 77, displays: []), "\(reason)",
                sourceLocation: sourceLocation)
        #expect(readings == expected, "\(reason)", sourceLocation: sourceLocation)
    }
}

@MainActor
@Test("Displays keep their places, stand from left to right, and are read twice")
func displaysOfAMac() {
    let mac = MacWithDisplays(Displays(
        FakeDisplay(20, width: 1_512, height: 982).with { $0.scale = 2 },
        FakeDisplay(10, x: -1_920, y: 120, width: 1_920, height: 1_080, screenY: -218),
        // It stands above the main display, and AppKit counts upwards.
        FakeDisplay(30, y: -720, width: 1_280, height: 720, screenY: 982).with { $0.scale = 2 }))
    #expect(mac.snapshot() == DisplaySnapshot(
        generation: 77,
        displays: [
            DisplayDescriptor(id: 10, frame: DesktopRect(x: -1_920, y: 120, width: 1_920, height: 1_080),
                              screenFrame: DesktopRect(x: -1_920, y: -218, width: 1_920, height: 1_080)),
            DisplayDescriptor(id: 30, frame: DesktopRect(x: 0, y: -720, width: 1_280, height: 720),
                              screenFrame: DesktopRect(x: 0, y: 982, width: 1_280, height: 720), scaleFactor: 2),
            DisplayDescriptor(id: 20, frame: DesktopRect(x: 0, y: 0, width: 1_512, height: 982), scaleFactor: 2),
        ],
        mainDisplayID: 20))
    let reading = ["count", "list of at most 4", "screens", "display 20", "display 10", "display 30"]
    #expect(mac.questions == reading + reading)
}

@MainActor
@Test("The camera housing lies between the two free areas at the top of a screen, wherever that screen is")
func cameraHousing() {
    typealias Screen = LiveDisplayCatalog.Screen
    let left = CGRect(x: 0, y: 1_073.5, width: 762.5, height: 33.5)
    let right = CGRect(x: 947.5, y: 1_073.5, width: 762.5, height: 33.5)
    let housing = Screen.housing(between: left, and: right, onScreenOfWidth: 1_710)
    #expect(housing == CGRect(x: 762.5, y: 0, width: 185, height: 33.5))
    for (left, right) in [(nil, nil), (.zero, .zero), (left, nil), (.zero, right), (left, left.insetBy(dx: -99, dy: 0))]
        as [(CGRect?, CGRect?)] {
        #expect(Screen.housing(between: left, and: right, onScreenOfWidth: 1_500) == nil)
    }
    let mac = MacWithDisplays(Displays(FakeDisplay(1), FakeDisplay(2, x: -1_710, y: 60, width: 1_710).with {
        $0.cameraHousing = housing
    }))
    #expect(mac.snapshot().displays.map(\.cameraHousing)
        == [DesktopRect(x: -947.5, y: 60, width: 185, height: 33.5), nil])
}

@MainActor
@Test("macOS may list the other displays in another order the second time")
func displaysInAnotherOrder() {
    let main = FakeDisplay(20), left = FakeDisplay(10, x: -1_200), right = FakeDisplay(30, x: 1_200)
    let snapshot = MacWithDisplays(Displays(main, left, right), Displays(main, right, left)).snapshot()
    #expect(snapshot.displays.map(\.id) == [10, 20, 30])
    #expect(snapshot.mainDisplay?.id == 20)
}

@MainActor
@Test("Displays that show the same picture count as one, also when the copy comes first")
func mirroredDisplays() {
    let main = FakeDisplay(200).with { $0.isInMirrorSet = true }
    let copy = FakeDisplay(100).with {
        $0.isInMirrorSet = true
        $0.mirrors = 200
    }
    let snapshot = MacWithDisplays(Displays(main, copy, FakeDisplay(300, x: 1_200))).snapshot()
    #expect(snapshot.displays.map(\.id) == [100, 300])
    #expect(snapshot.displays.map(\.mirrorGroupID) == [200, nil])
    #expect(snapshot.mainDisplay?.id == 100)
}

@MainActor
@Test("When the hardware copies the picture, macOS lists only one display of the set")
func displayMirroredByHardware() {
    let snapshot = MacWithDisplays(Displays(FakeDisplay(500).with { $0.isInMirrorSet = true })).snapshot()
    #expect(snapshot.displays.map(\.mirrorGroupID) == [500])
    #expect(snapshot.mainDisplay?.id == 500)
}

@MainActor
@Test("Displays that macOS cannot list, or lists twice, give an empty snapshot")
func unusableList() {
    let two = Displays(FakeDisplay(1), FakeDisplay(2, x: 1_200))
    MacWithDisplays(Displays()).expectNoDisplays(afterReadings: 1, "no display")
    for (reason, displays) in [
        ("they cannot be counted", two.with { $0.counting = .failure }),
        ("they cannot be listed", two.with { $0.listing = .failure }),
        ("one was added after the count", two.with { $0.latecomers = [3] }),
        ("one is listed twice", Displays(FakeDisplay(1), FakeDisplay(1).with { $0.screenNumbers = [] })),
        ("one has no ID", Displays(FakeDisplay(0), FakeDisplay(1, x: 1_200))),
    ] {
        MacWithDisplays(displays).expectNoDisplays(afterReadings: 1, reason)
        MacWithDisplays(two, displays).expectNoDisplays(afterReadings: 2, reason)
    }
}

@MainActor
@Test("Each display needs exactly one screen, and each screen needs a display",
      arguments: [[], [nil], [3], [2, 2], [2, 3]] as [[UInt32?]])
func screensThatDoNotFit(numbers: [UInt32?]) {
    let second = FakeDisplay(2, x: 1_200).with { $0.screenNumbers = numbers.map { $0.map(NSNumber.init(value:)) } }
    MacWithDisplays(Displays(FakeDisplay(1), second)).expectNoDisplays(afterReadings: 1, "\(numbers)")
}

@MainActor
@Test("One display with a value that makes no sense empties the whole snapshot")
func valuesThatMakeNoSense() {
    let changes: [(String, (inout FakeDisplay) -> Void)] = [
        ("no place", { $0.bounds.origin.x = .nan }),
        ("no width", { $0.bounds.size.width = 0 }),
        ("an endless height", { $0.bounds.size.height = .infinity }),
        ("too narrow for a grid", { $0.bounds.size.width = 36 }),
        ("a screen without a size", { $0.screenFrame = .zero }),
        ("no scale", { $0.scale = 0 }),
        ("a scale that is no number", { $0.scale = .nan }),
        ("a copy of a display that is not there", { $0.isInMirrorSet = true; $0.mirrors = 3 }),
        ("a copy of a display that is not mirrored", { $0.isInMirrorSet = true; $0.mirrors = 1 }),
        ("a copy of itself", { $0.isInMirrorSet = true; $0.mirrors = 2 }),
    ]
    for (reason, change) in changes {
        MacWithDisplays(Displays(FakeDisplay(1), FakeDisplay(2, x: 1_200).with(change)))
            .expectNoDisplays(afterReadings: 1, reason)
    }
    let mirrored = FakeDisplay(1).with { $0.isInMirrorSet = true }
    let copy = FakeDisplay(2).with { $0.isInMirrorSet = true; $0.mirrors = 1 }
    MacWithDisplays(Displays(mirrored, copy.with { $0.isInMirrorSet = false }))
        .expectNoDisplays(afterReadings: 1, "a copy outside the mirror set")
    MacWithDisplays(Displays(mirrored, copy, FakeDisplay(3).with { $0.isInMirrorSet = true; $0.mirrors = 2 }))
        .expectNoDisplays(afterReadings: 1, "a copy of a copy")
}

@MainActor
@Test("Displays that change while they are read give an empty snapshot")
func displaysThatChange() {
    let main = FakeDisplay(1), second = FakeDisplay(2, x: 1_200)
    let changed: [(String, Displays)] = [
        ("another display", Displays(main, FakeDisplay(3, x: 1_200))),
        ("another main display", Displays(second, main)),
        ("another place", Displays(main, FakeDisplay(2, x: 1_220).with { $0.screenFrame = second.screenFrame })),
        ("another place of the screen", Displays(main, second.with { $0.screenFrame.origin.y = 20 })),
        ("another scale", Displays(main, second.with { $0.scale = 2 })),
        ("a mirror set", Displays(main, second.with { $0.isInMirrorSet = true })),
        ("no screen", Displays(main, second.with { $0.screenNumbers = [] })),
    ]
    for (reason, displays) in changed {
        MacWithDisplays(Displays(main, second), displays).expectNoDisplays(afterReadings: 2, reason)
    }
}

@MainActor
@Test("Only a change of the displays closes what is open. macOS also reports when only the Dock has another size")
func changeOfTheDisplays() {
    let one = FakeDisplay(1), two = FakeDisplay(2, x: 1_200)
    let mac = MacWithDisplays(Displays(one)), center = NotificationCenter(), stage = RuntimeStage()
    let displays = LiveDisplays(catalog: mac.catalog, center: center)
    displays.observe { [stage] in
        stage.runtime.replaceEnvironment(stage.environment.with(\.displaySnapshot, displays.snapshot))
    }
    func report() { center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil) }

    stage.openGrid()
    report()
    #expect(stage.frame != nil && displays.snapshot.generation == 1)

    mac.change(to: Displays(one, two))
    // The settings changed at the same time, so the app has already looked. The change still counts.
    #expect(displays.snapshot.generation == 2)
    report()
    #expect(stage.frame == nil && stage.phase == .ready)

    stage.openGrid()
    stage.tap("RightBracket")
    report()
    #expect(stage.frame?.geometry.display.id == 2)
    mac.change(to: Displays(one))
    report()
    #expect(stage.frame == nil && displays.snapshot.generation == 3)
}

@Test("Only a positive whole number that is small enough is the ID of a display")
func numberOfAScreen() {
    let tooLarge = UInt64(UInt32.max) + 1
    for number: NSNumber? in [nil, 0, -1, 1.5, NSNumber(value: tooLarge), NSNumber(value: tooLarge + 1),
                              NSNumber(value: UInt64.max), NSNumber(value: Double.nan),
                              NSNumber(value: Double.infinity)] {
        #expect(NativeDisplayIDParser.parse(number) == nil, "\(String(describing: number))")
    }
    #expect(NativeDisplayIDParser.parse(1) == 1)
    #expect(NativeDisplayIDParser.parse(NSNumber(value: UInt32.max)) == .max)
}
