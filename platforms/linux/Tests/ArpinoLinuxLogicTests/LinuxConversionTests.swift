import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

@Suite("Linux conversions")
struct LinuxConversionTests {
    // MARK: Keys

    @Test func keyNamesFollowPosition() {
        let expected: [UInt16: String] = [
            1: "Escape", 2: "1", 11: "0", 14: "Delete", 15: "Tab", 16: "Q", 28: "Return",
            30: "A", 39: "Semicolon", 40: "Quote", 41: "Grave", 43: "Backslash", 44: "Z",
            50: "M", 53: "Slash", 57: "Space", 59: "F1", 68: "F10", 87: "F11", 88: "F12",
            103: "ArrowUp", 108: "ArrowDown", 105: "ArrowLeft", 106: "ArrowRight",
            104: "PageUp", 109: "PageDown",
        ]
        for (code, name) in expected { #expect(LinuxKeyTable.name(code) == name, "\(code)") }
        // Number pad, keypad Enter, Caps Lock, media and unknown keys.
        for code: UInt16 in [0, 58, 69, 71, 79, 83, 86, 96, 102, 110, 111, 113, 240, 500] {
            #expect(LinuxKeyTable.name(code) == nil, "\(code)")
        }
    }

    @Test func modifiersKeepTheirSide() {
        let expected: [UInt16: WindowsModifierKey] = [
            42: .leftShift, 54: .rightShift, 29: .leftControl, 97: .rightControl,
            56: .leftAlt, 100: .rightAlt, 125: .leftWindows, 126: .rightWindows,
        ]
        for code in UInt16(0)..<0x2FF { #expect(LinuxKeyTable.modifier(code) == expected[code]) }
    }

    @Test func buttonsAreNeverResent() {
        #expect(!LinuxKeyTable.resendable.contains(0x110))
        #expect(!LinuxKeyTable.resendable.contains(0x14A))
        #expect(LinuxKeyTable.resendable.contains(58))
        #expect(LinuxKeyTable.resendable.contains(LinuxKeyTable.harmless))
    }

    @Test func timesStrictlyIncrease() {
        var translator = LinuxKeyTranslator()
        #expect(translator.stamp(10) == 10)
        #expect(translator.stamp(10) == 11)
        #expect(translator.stamp(5) == 12)
        #expect(translator.stamp(100) == 100)
    }

    @Test func aKeyOnTwoKeyboardsIsOneKey() {
        var t = LinuxKeyTranslator()
        guard case .key(let first, _) = t.press(30, device: 1, at: 1),
              case .key(let again, _) = t.press(30, device: 2, at: 2) else { Issue.record(); return }
        #expect(!first.isRepeat && again.isRepeat)
        #expect(t.release(30, device: 1, at: 3) == nil)
        guard case .key(let last, _)? = t.release(30, device: 2, at: 4) else { Issue.record(); return }
        #expect(last.phase == .up)
        #expect(t.release(30, device: 2, at: 5) == nil)
    }

    // MARK: Devices

    static let letters = Set(UInt16(1)...88)

    /// As in /sys/class/input/event*/device/capabilities/key.
    @Test func capabilitiesAreReadFromTheKernelsText() {
        let codes = LinuxDeviceDescription.codes
        #expect(codes("0\n") == [])
        #expect(codes("120013\n") == [0, 1, 4, 17, 20])
        #expect(codes("1 0 8000000000000002\n") == [1, 63, 128])
        #expect(codes("ffffffffffffffff fffffffffffffffe") == Set(1...127))
    }

    @Test func devicesAreClassified() {
        typealias D = LinuxDeviceDescription
        func role(_ d: D) -> LinuxDeviceRole { LinuxDeviceClassifier.role(of: d) }
        #expect(role(D(name: "keyboard", keys: Self.letters)) == .keyboard)
        // A keyboard with a volume knob and a scroll wheel but no pointer.
        #expect(role(D(name: "knob", keys: Self.letters, relativeAxes: [6, 8], absoluteAxes: [32])) == .keyboard)
        // Remote desktop keyboard: declares every code, moves nothing.
        #expect(role(D(name: "remote", keys: Set(1..<0x2FF))) == .keyboard)
        // Gaming mouse whose node also has a full key map.
        #expect(role(D(name: "mouse with keys", keys: Self.letters.union([0x110]), relativeAxes: [0, 1, 8])) == .pointer)
        #expect(role(D(name: "keyboard and touchpad", keys: Self.letters.union([0x110]), absoluteAxes: [0, 1])) == .pointer)
        #expect(role(D(name: "mouse", keys: [0x110, 0x111], relativeAxes: [0, 1, 8])) == .pointer)
        #expect(role(D(name: "media keys", keys: [113, 114, 115])) == .other)
        #expect(role(D(name: "power button", keys: [116])) == .other)
        #expect(role(D(name: "motion sensor", absoluteAxes: [3, 4])) == .ignored)
        #expect(role(D(name: "ours", physicalPath: "works.merisi.arpino/keyboard", keys: Self.letters)) == .ignored)
    }

    // MARK: Displays

    static let desk = LinuxOutput(
        name: "DP-1", modeWidth: 3840, modeHeight: 2160,
        logicalX: 0, logicalY: 0, logicalWidth: 2649, logicalHeight: 1490)

    @Test func scaleIsRecoveredFromTheRoundedSize() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.desk]))
        #expect(layout.entries[0].scale == 1.45)
        #expect(layout.monitors[0].dpi == 139)
        #expect(layout.monitors[0].isPrimary)
        #expect(layout.desktop == WindowsVirtualDesktop(left: 0, top: 0, width: 3840, height: 2160))
        var rounded = Self.desk
        rounded.logicalWidth = 2648
        #expect(try #require(LinuxDisplayLayout(outputs: [rounded])).entries[0].scale == 1.45)
        for step in 60...480 {
            let scale = Double(step) / 120
            let output = LinuxOutput(
                name: "X", modeWidth: 2560, modeHeight: 1440, logicalX: 0, logicalY: 0,
                logicalWidth: Int32((2560 / scale).rounded()),
                logicalHeight: Int32((1440 / scale).rounded()))
            let found = try #require(LinuxDisplayLayout(outputs: [output])).entries[0].scale
            #expect(abs(found - scale) <= 1.0 / 60, "\(scale)")
        }
    }

    @Test func untrustworthyOutputsAreRefused() {
        #expect(LinuxDisplayLayout(outputs: []) == nil)
        #expect(LinuxDisplayLayout(outputs: [Self.desk, Self.desk]) == nil)
        var bad = Self.desk
        bad.logicalHeight = 900
        #expect(LinuxDisplayLayout(outputs: [bad]) == nil)
        bad.logicalHeight = 0
        #expect(LinuxDisplayLayout(outputs: [bad]) == nil)
        bad = Self.desk
        bad.logicalX = -1
        #expect(LinuxDisplayLayout(outputs: [bad]) == nil)
        bad.logicalX = 0
        bad.logicalY = 100
        #expect(LinuxDisplayLayout(outputs: [bad]) == nil)
    }

    @Test func duplicateAndOverlappingOutputsAreNotAStablePointerSpace() throws {
        var other = Self.desk
        other.name = "SECOND"
        #expect(LinuxDisplayLayout(outputs: [Self.desk, other]) == nil)
        other.logicalX = Self.desk.logicalWidth - 1
        #expect(LinuxDisplayLayout(outputs: [Self.desk, other]) == nil)
        other.logicalX += 1
        let pair = try #require(LinuxDisplayLayout(outputs: [Self.desk, other]))
        #expect(pair.pixel(atLogicalX: .max, y: .min) == nil)
        #expect(pair.pixel(atLogicalX: .min, y: .max) == nil)
        other.transform = 8
        #expect(LinuxDisplayLayout(outputs: [other]) == nil)
    }

    @Test func theSameReadingAfterRescalingDoesNotAuthorizeAnOldPixel() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.desk]))
        var mapper = LinuxPointerMapper()
        let target = try #require(move(1001, 501, &mapper, layout)?.target)
        var full = Self.desk
        full.logicalWidth = full.modeWidth
        full.logicalHeight = full.modeHeight
        let fresh = try #require(LinuxDisplayLayout(outputs: [full]))
        let newPixel = LinuxCursorReading.pixel(x: target.readingX, y: target.readingY, lastTarget: target, layout: fresh)
        #expect(newPixel == WindowsPhysicalPixel(x: target.readingX, y: target.readingY))
        #expect(newPixel != target.pixel)
    }

    @Test func mixedScalesNeverOverlapAndSatisfyTheSharedMapper() throws {
        let right = LinuxOutput(
            name: "HDMI-A-1", modeWidth: 1920, modeHeight: 1080, transform: 1,
            logicalX: 2649, logicalY: 0, logicalWidth: 1080, logicalHeight: 1920)
        let below = LinuxOutput(
            name: "DP-2", modeWidth: 2560, modeHeight: 1440,
            logicalX: 0, logicalY: 1490, logicalWidth: 2048, logicalHeight: 1152)
        let layout = try #require(LinuxDisplayLayout(outputs: [right, below, Self.desk]))
        #expect(layout.monitors.map(\.isPrimary) == [false, false, true])
        #expect(layout.monitors[0].rotationDegrees == 90)
        let rects = layout.monitors.map(\.monitorRect)
        for i in rects.indices {
            for j in rects.indices where j > i {
                let (a, b) = (rects[i], rects[j])
                #expect(a.right <= b.left || b.right <= a.left || a.bottom <= b.top || b.bottom <= a.top)
            }
        }
        #expect(WindowsDisplayMapper.snapshot(
            monitors: layout.monitors, generation: 1, desktopContextGeneration: 1) != nil)
    }

    // MARK: Pointer

    /// The compositor's own arithmetic: axis value to logical place.
    private func place(_ value: Int32, _ extent: Int32) -> Double {
        Double(value) * Double(extent) / 65536
    }

    private func move(_ x: Int32, _ y: Int32, _ mapper: inout LinuxPointerMapper, _ layout: LinuxDisplayLayout)
        -> (frames: [[LinuxPointerEvent]], target: LinuxPointerTarget?)? {
        let planner = WindowsPointerInputPlanner(marker: 1, desktop: layout.desktop, buttonsSwapped: false)
        return planner.move(toPixelX: x, pixelY: y).flatMap { mapper.frames(for: $0, layout: layout) }
    }

    @Test func everyPixelLandsOnItself() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.desk]))
        var mapper = LinuxPointerMapper()
        for x in stride(from: Int32(0), to: 3840, by: 1) {
            let y = x * 2159 / 3839
            let result = try #require(move(x, y, &mapper, layout))
            let events = try #require(result.frames.last)
            let logicalX = place(events[0].value, 2649), logicalY = place(events[1].value, 1490)
            #expect(Int32((logicalX * 1.45).rounded(.down)) == x)
            #expect(Int32((logicalY * 1.45).rounded(.down)) == y)
            #expect(result.target?.pixel == WindowsPhysicalPixel(x: x, y: y))
            #expect(result.target?.readingX == Int32(logicalX.rounded()))
        }
    }

    @Test func repeatedMoveStepsAsideFirst() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.desk]))
        var mapper = LinuxPointerMapper()
        #expect(try #require(move(100, 100, &mapper, layout)).frames.count == 1)
        let again = try #require(move(100, 100, &mapper, layout)).frames
        #expect(again.count == 2)
        #expect(again[0][0].value != again[1][0].value)
        #expect(try #require(move(101, 100, &mapper, layout)).frames.count == 1)
    }

    @Test func theLastPixelAt175PercentMustNotCrossOntoTheNextScreen() throws {
        let left = LinuxOutput(name: "LEFT", modeWidth: 3840, modeHeight: 2160,
                               logicalX: 0, logicalY: 0, logicalWidth: 2194, logicalHeight: 1234)
        let right = LinuxOutput(name: "RIGHT", modeWidth: 1920, modeHeight: 1080,
                                logicalX: 2194, logicalY: 0, logicalWidth: 1920, logicalHeight: 1080)
        let below = LinuxOutput(name: "BELOW", modeWidth: 1920, modeHeight: 1080,
                                logicalX: 0, logicalY: 1234, logicalWidth: 1920, logicalHeight: 1080)
        let layout = try #require(LinuxDisplayLayout(outputs: [left, right, below]))
        var mapper = LinuxPointerMapper()
        for (x, y) in [(3839, 100), (100, 2159), (3839, 2159)] as [(Int32, Int32)] {
            let point = try #require(layout.logicalPoint(of: WindowsPhysicalPixel(x: x, y: y)))
            #expect(point.x < 2194 && point.y < 1234)
            let events = try #require(move(x, y, &mapper, layout)?.frames.last)
            let actualX = place(events[0].value, layout.logicalWidth)
            let actualY = place(events[1].value, layout.logicalHeight)
            #expect(actualX < 2194 && actualY < 1234)
            #expect(Int32(actualX * 1.75) == x && Int32(actualY * 1.75) == y)
        }
    }

    @Test func aPixelOutsideTheRoundedOutputHasNoDestination() throws {
        let output = LinuxOutput(name: "LEFT", modeWidth: 3840, modeHeight: 2160,
                                 logicalX: 0, logicalY: 0, logicalWidth: 1745, logicalHeight: 982)
        let layout = try #require(LinuxDisplayLayout(outputs: [output]))
        // At 220%, the 1745 logical units cover exactly 3839 pixels.
        var mapper = LinuxPointerMapper()
        #expect(move(3838, 10, &mapper, layout) != nil)
        #expect(move(3839, 10, &mapper, layout) == nil)
    }

    @Test func edgeMovesStayOnTheirDisplayAcrossFractionalScales() throws {
        for tick in 60...480 {
            let scale = Double(tick) / 120
            let screen = LinuxOutput(name: "UPPER", modeWidth: 3840, modeHeight: 2160, logicalX: 0, logicalY: 0,
                                     logicalWidth: Int32((3840 / scale).rounded()),
                                     logicalHeight: Int32((2160 / scale).rounded()))
            let side = LinuxOutput(name: "RIGHT", modeWidth: 1920, modeHeight: 1080,
                                   logicalX: screen.logicalWidth, logicalY: 0, logicalWidth: 1920, logicalHeight: 1080)
            let layout = try #require(LinuxDisplayLayout(outputs: [screen, side]))
            var mapper = LinuxPointerMapper()
            for entry in layout.entries {
                let rect = entry.monitor.monitorRect, output = entry.output
                for pixel in [WindowsPhysicalPixel(x: rect.left, y: rect.top),
                              WindowsPhysicalPixel(x: rect.right - 1, y: rect.bottom - 1)] {
                    guard let point = layout.logicalPoint(of: pixel) else {
                        // A clipped corner can be smaller than one device tick.
                        #expect(pixel.x == rect.right - 1 && entry.scale > 1)
                        #expect(move(pixel.x, pixel.y, &mapper, layout) == nil)
                        continue
                    }
                    let x = point.x - Double(output.logicalX), y = point.y - Double(output.logicalY)
                    #expect(x >= 0 && x < Double(output.logicalWidth) && y >= 0 && y < Double(output.logicalHeight))
                    #expect(Int32(x * entry.scale) == pixel.x - rect.left)
                    #expect(Int32(y * entry.scale) == pixel.y - rect.top)
                    let destination = try #require(move(pixel.x, pixel.y, &mapper, layout)?.frames.last)
                    #expect(place(destination[0].value, layout.logicalWidth) == point.x)
                    #expect(place(destination[1].value, layout.logicalHeight) == point.y)
                    let repeated = try #require(move(pixel.x, pixel.y, &mapper, layout)?.frames.first?.first)
                    let transient = place(repeated.value, layout.logicalWidth) - Double(output.logicalX)
                    #expect(transient >= 0 && transient < Double(output.logicalWidth))
                }
            }
        }
    }

    @Test func buttonsAreSingleEdges() {
        var mapper = LinuxPointerMapper()
        let planner = WindowsPointerInputPlanner(
            marker: 1, desktop: WindowsVirtualDesktop(left: 0, top: 0, width: 1, height: 1),
            buttonsSwapped: false)
        let expected: [(PointerButton, UInt16)] = [
            (.primary, 0x110), (.secondary, 0x111), (.middle, 0x112), (.back, 0x113), (.forward, 0x114),
        ]
        for (button, code) in expected {
            for isDown in [true, false] {
                // No layout: a release must be possible with no display facts.
                let result = mapper.frames(for: planner.button(button, isDown: isDown), layout: nil)
                #expect(result?.frames == [[LinuxPointerEvent(1, code, isDown ? 1 : 0)]])
            }
        }
        #expect(mapper.frames(for: WindowsMouseInput(flags: 0, extraInfo: 1), layout: nil) == nil)
        #expect(mapper.frames(for: WindowsMouseInput(flags: 0x8001, extraInfo: 1), layout: nil) == nil)
    }

    @Test func wheelKeepsTheFineAmountAndStepsPerNotch() {
        var mapper = LinuxPointerMapper()
        func wheel(_ amount: Int32, _ flag: UInt32 = WindowsMouseInput.MOUSEEVENTF_WHEEL) -> [LinuxPointerEvent] {
            mapper.frames(for: WindowsMouseInput(
                mouseData: UInt32(bitPattern: amount), flags: flag, extraInfo: 1), layout: nil)!.frames[0]
        }
        #expect(wheel(240) == [LinuxPointerEvent(2, 11, 240), LinuxPointerEvent(2, 8, 2)])
        #expect(wheel(-120) == [LinuxPointerEvent(2, 11, -120), LinuxPointerEvent(2, 8, -1)])
        var notches: Int32 = 0
        for _ in 0..<40 { notches += wheel(3).last.map { $0.code == 8 ? $0.value : 0 } ?? 0 }
        #expect(notches == 1)
        #expect(wheel(120, WindowsMouseInput.MOUSEEVENTF_HWHEEL)
            == [LinuxPointerEvent(2, 12, 120), LinuxPointerEvent(2, 6, 1)])
        _ = wheel(119)
        #expect(wheel(.max).last?.value == Int32((Int64(Int32.max) + 119) / 120))
        _ = wheel(-119)
        #expect(wheel(.min).last?.value == Int32((Int64(Int32.min) - 119) / 120))
    }

    @Test func aReadingIsExactOnlyWhereArpinoPutThePointer() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.desk]))
        var mapper = LinuxPointerMapper()
        let target = try #require(move(1001, 501, &mapper, layout)?.target)
        #expect(LinuxCursorReading.pixel(
            x: target.readingX, y: target.readingY, lastTarget: target, layout: layout) == target.pixel)
        #expect(LinuxCursorReading.pixel(x: 0, y: 0, lastTarget: target, layout: layout)
            == WindowsPhysicalPixel(x: 0, y: 0))
        // The compositor may round the last pixel up to the output's size.
        #expect(LinuxCursorReading.pixel(x: 2649, y: 1490, lastTarget: nil, layout: layout)
            == WindowsPhysicalPixel(x: 3839, y: 2159))
        #expect(LinuxCursorReading.pixel(x: 4000, y: 10, lastTarget: nil, layout: layout) == nil)
    }

    // MARK: Session, text, settings

    @Test func lockIsReportedOncePerChange() {
        var facts = LinuxSessionFacts()
        #expect(facts.replace(with: []) == [])
        #expect(facts.block(.screenSaver) == [.sessionLocked])
        #expect(facts.block(.lockedHint) == [])
        #expect(facts.replace(with: .lockedHint) == [])
        #expect(!facts.isUsable)
        #expect(facts.replace(with: []) == [.sessionUnlocked])
        #expect(facts.block(.inactive) == [.consoleDisconnected])
        #expect(facts.replace(with: []) == [.consoleConnected])
        #expect(facts.block(.sleeping) == [.suspending])
        // Awake, and locked by now: never usable in between.
        facts.awake()
        #expect(facts.block(.lockedHint) == [.sessionLocked])
        #expect(facts.replace(with: .lockedHint) == [.resumed])
        #expect(facts.replace(with: []) == [.sessionUnlocked])
        #expect(facts.isUsable)
    }

    @Test func aStateThatCannotBeReadCountsAsLocked() {
        var facts = LinuxSessionFacts()
        #expect(facts.block(.unknown) == [.sessionLocked])
        #expect(!facts.isUsable)
        #expect(facts.replace(with: [.lockedHint, .inactive]) == [.consoleDisconnected])
        #expect(facts.replace(with: []) == [.sessionUnlocked, .consoleConnected])
    }

    @Test func screensNoOneHasAreRefused() {
        typealias Change = (inout LinuxOutput) -> Void
        let changes: [Change] = [
            { $0.logicalX = .max }, { $0.logicalY = .min }, { $0.logicalWidth = .max },
            { $0.modeWidth = .max; $0.logicalWidth = .max }, { $0.modeHeight = -1 },
            { $0.logicalX = 2_000_000 }]
        for change in changes {
            var output = Self.desk
            change(&output)
            #expect(LinuxDisplayLayout(outputs: [output]) == nil)
        }
    }

    /// Every number is one a screen could have, but not all of them together:
    /// a scale of 32767 puts the place far outside what a pixel can be named.
    @Test func aPlaceThatNoPixelNumberCanHoldIsRefused() {
        for (x, y) in [(1_000_000, 0), (0, 1_000_000), (-1_000_000, 0), (0, -1_000_000)] as [(Int32, Int32)] {
            #expect(LinuxDisplayLayout(outputs: [LinuxOutput(
                name: "invalid", modeWidth: 32_767, modeHeight: 32_767, logicalX: x, logicalY: y,
                logicalWidth: 1, logicalHeight: 1)]) == nil)
        }
    }

    @Test func configurationFolderFollowsTheStandard() {
        typealias L = LinuxConfigurationLocation
        #expect(L.root(environment: ["HOME": "/home/x"]) == "/home/x/.config")
        #expect(L.root(environment: ["HOME": "/home/x", "XDG_CONFIG_HOME": "/cfg/"]) == "/cfg")
        #expect(L.root(environment: ["HOME": "/home/x", "XDG_CONFIG_HOME": "cfg"]) == "/home/x/.config")
        #expect(L.root(environment: [:]) == nil)
        let paths = L.paths(root: "/home/x/.config")
        #expect(paths?.configurationFile == "/home/x/.config/arpino/config.json")
        #expect(paths?.lastKnownGoodFile == "/home/x/.config/arpino/config.last-known-good.json")
        #expect(paths?.backupsDirectory == "/home/x/.config/arpino/backups")
        #expect(L.paths(root: "relative") == nil)
    }

    @Test func trayNeverNamesWindows() {
        for context in [WindowsProtectedContext.sessionLocked, .secureDesktop, .elevatedForegroundWindow] {
            let model = WindowsTrayModel.make(
                status: .previewReady, facts: WindowsHostFacts(protectedContext: context), wording: .linux)
            let text = String(describing: model).lowercased()
            #expect(!text.contains("security prompt") && !text.contains("administrator") && !text.contains(" pc "))
        }
    }

    @Test func desktopSettingsAreRead() {
        let plain = LinuxDesktopAppearance.appearance(kdeglobals: "[KDE]\nAnimationDurationFactor=1\n[General]\nColorScheme=BreezeDark\n")
        #expect(!plain.reduceMotion && !plain.highContrast)
        let changed = LinuxDesktopAppearance.appearance(kdeglobals: "[Other]\nAnimationDurationFactor=1\n[KDE]\nAnimationDurationFactor=0\n[General]\nColorScheme=Breeze High Contrast\n")
        #expect(changed.reduceMotion && changed.highContrast)
        #expect(!LinuxDesktopAppearance.appearance(kdeglobals: "").reduceMotion)
    }

    @Test func trayFollowsTheWindowPaletteBeforeTheSchemeName() {
        func darkInk(_ text: String) -> Bool { LinuxDesktopAppearance(kdeglobals: text).darkTrayInk }
        #expect(darkInk("[General]\nColorScheme=BreezeLight"))
        #expect(!darkInk("[General]\nColorScheme=BreezeDark"))
        #expect(darkInk("[General]\nColorScheme=Custom\n[Colors:Window]\nBackgroundNormal=240,243,245"))
        #expect(!darkInk("[General]\nColorScheme=BreezeLight\n[Colors:Window]\nBackgroundNormal=32,35,38"))
        #expect(!darkInk("[Colors:Selection]\nBackgroundNormal=255,255,255"))
        #expect(!darkInk("[Colors:Window]\nBackgroundNormal=256,255,255"))
        #expect(!darkInk("[Colors:Window]\nBackgroundNormal=255,,255"))
    }
}
