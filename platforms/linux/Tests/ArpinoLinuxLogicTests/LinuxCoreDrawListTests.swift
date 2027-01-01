@testable import ArpinoCore
@testable import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Testing

struct LinuxCoreDrawListTests {
    private func initial(width: Double, height: Double, scale: Double = 1) -> OverlayFrame {
        let settings = LinuxProfile.defaults
        let display = DisplayDescriptor(id: 1, frame: .init(x: -width, y: 100, width: width, height: height),
                                        scaleFactor: scale)
        return OverlayFrame(presentationGeneration: 1, theme: .init(settings.appearance, macOS: .init()),
                            geometry: .init(display: display), grid: GridEngine(keyMatrix: settings.runtime.gridKeys).snapshot)
    }

    private func labels(_ frame: OverlayFrame) -> [WindowsDrawText] {
        LinuxCoreDrawList.commands(for: frame).compactMap { if case .text(let text) = $0 { return text }; return nil }
    }

    @Test(arguments: [1.0, 1.5, 2.0])
    func hintFitsBetweenRowsAtEveryScale(scale: Double) throws {
        for (width, height) in [(800.0, 480.0), (1280, 800), (900, 1600), (1920, 1080)] {
            let frame = initial(width: width, height: height, scale: scale), all = labels(frame)
            try #require(all.count == 257)
            let hint = try #require(all.last)
            let boundary = height * scale * 15 / 16
            #expect(abs(hint.box.y + hint.box.height / 2 - boundary) < 0.01)
            #expect(hint.box.x >= 0 && hint.box.maxX <= width * scale)
            let row = try #require(all.first)
            #expect(row.sizePixels * 1.15 + hint.box.height <= height * scale / 16)
            #expect(hint.sizePixels >= 8 * scale)
        }
    }

    @Test func lightTintDoesNotReduceLabelOrLineStrength() throws {
        let frame = initial(width: 1280, height: 800)
        #expect(!frame.theme.isTranslucent)
        let commands = LinuxCoreDrawList.commands(for: frame)
        guard case .fillRoundedRect(_, _, let background) = commands.first else {
            Issue.record("Missing grid background")
            return
        }
        #expect(background.alpha == frame.theme.color(.backdrop).alpha * 0.5)
        let label = try #require(labels(frame).first)
        #expect(label.color.alpha == 0.5)
        #expect(commands.contains { command in
            if case .strokeLine(_, _, _, let color, _) = command { return abs(color.alpha - 0.3) < 0.000001 }
            return false
        })
    }

    @Test(arguments: [1.0, 1.35, 1.45, 2.0])
    func optionalBlurFollowsTheGridAtFractionalScale(scale: Double) throws {
        let w = Int32((3840 / scale).rounded()), h = Int32((2160 / scale).rounded())
        let output = LinuxOutput(name: "Panel", modeWidth: 3840, modeHeight: 2160, logicalX: 0, logicalY: 0,
                                 logicalWidth: w, logicalHeight: h)
        let layout = try #require(LinuxDisplayLayout(outputs: [output]))
        let entry = layout.entries[0]
        let display = try #require(LinuxCoreGeometry.displays(layout.monitors, generation: 1).displays.first)
        let geometry = OverlayGeometry(display: display)
        var appearance = LinuxProfile.defaults.appearance
        var grid = GridEngine(keyMatrix: LinuxProfile.defaults.runtime.gridKeys)
        func frame() -> OverlayFrame {
            OverlayFrame(presentationGeneration: 1, theme: .init(appearance, macOS: .init()),
                         geometry: geometry, grid: grid.snapshot)
        }
        #expect(LinuxCoreDrawList.blurRegion(for: frame(), on: entry) == nil)
        appearance.isTranslucent = true
        let full = try #require(LinuxCoreDrawList.blurRegion(for: frame(), on: entry))
        #expect(full.x == 0 && full.y == 0 && full.width == w && full.height == h)
        for key in ["W", "L"] {
            _ = grid.handle(.selectionKey(key))
            let current = frame()
            let blur = try #require(LinuxCoreDrawList.blurRegion(for: current, on: entry))
            guard case .fillRoundedRect(let rect, _, _) = LinuxCoreDrawList.commands(for: current).first else {
                Issue.record("Missing grid background")
                return
            }
            // The compositor stretches the rounded buffer to the surface.
            // Cover the drawn rectangle with less than one extra unit per edge.
            let sx = Double(w) / (Double(w) * scale).rounded(), sy = Double(h) / (Double(h) * scale).rounded()
            #expect((0..<1).contains(rect.x * sx - Double(blur.x)))
            #expect((0..<1).contains(rect.y * sy - Double(blur.y)))
            #expect((0..<1).contains(Double(blur.x + blur.width) - min(Double(w), rect.maxX * sx)))
            #expect((0..<1).contains(Double(blur.y + blur.height) - min(Double(h), rect.maxY * sy)))
        }
    }

    @Test func openingUsesTheSamePathsLabelsAndStatusAsTheSettledFrame() throws {
        for scale in [1.0, 1.45, 2] {
            let frame = initial(width: 1920, height: 1080, scale: scale)
            let commands = LinuxCoreDrawList.commands(for: frame, opening: true)
            guard case .gridOpening(_, 16, 16, .current, 600, 0.035, let expansion?) = commands.last else {
                Issue.record("expected the curved opening")
                return
            }
            #expect(Array(commands.dropLast()) == LinuxCoreDrawList.commands(for: frame))
            #expect(expansion.lines.upperBound == expansion.labels.lowerBound)
            #expect(expansion.labels.count == frame.layout.cells.count * 3)
            for i in stride(from: expansion.labels.lowerBound, to: expansion.labels.upperBound, by: 3) {
                guard case .fillRoundedRect(let plate, _, _) = commands[i],
                      case .strokeRoundedRect(let outline, _, _, _) = commands[i + 1],
                      case .text(let glyph) = commands[i + 2], glyph.box == plate, outline == plate else {
                    Issue.record("each label travels with its plate and outline")
                    return
                }
            }
        }
    }

    @Test func reducedMotionSkipsBothEntranceAndSelection() throws {
        let settings = LinuxProfile.defaults
        var grid = GridEngine(keyMatrix: settings.runtime.gridKeys)
        let reduced = VisualTheme(settings.appearance, macOS: .init(reduceMotion: true))
        let geometry = initial(width: 1280, height: 800).geometry
        for key in ["", "W", "L"] {
            if !key.isEmpty { _ = grid.handle(.selectionKey(key)) }
            let frame = OverlayFrame(presentationGeneration: 1, theme: reduced, geometry: geometry, grid: grid.snapshot)
            let list = LinuxCoreDrawList.commands(for: frame, opening: true)
            #expect(!list.isEmpty)
            for command in list {
                switch command {
                case .gridOpening, .selectionFeedback: Issue.record("unexpected motion")
                default: continue
                }
            }
        }
    }

    @Test func closingNoticeAvoidsThePointerAndFitsANegativeOriginDisplay() throws {
        let bounds = WindowsPixelRect(left: -1920, top: -135, right: 0, bottom: 945)
        let monitor = WindowsMonitorRecord(deviceName: "Second", monitorRect: bounds, workRect: bounds, dpi: 144,
                                           isPrimary: false, rotationDegrees: 0)
        let theme = initial(width: 1280, height: 720, scale: 1.5).theme
        for x: Int32 in [-1920, -880, -1] {
            for y: Int32 in [-135, 485, 944] {
                let commands = LinuxClosingNotice.draw(ClosingReason.clickCancelledByWindowChange.linuxNotice,
                    near: .init(x: x, y: y), on: monitor, theme: theme)
                guard case .fillRoundedRect(let box, _, _) = commands.first else {
                    Issue.record("Missing notice")
                    return
                }
                #expect(box.x > 0 && box.y > 0 && box.maxX < 1920 && box.maxY < 1080)
                #expect(box.y > Double(y + 135) || box.maxY < Double(y + 135))
            }
        }
    }

    @Test func freeModeShowsButtonDirectionAndDrag() throws {
        var frame = initial(width: 1280, height: 800)
        var keys = FreeModeHeldKeys()
        let origin = NormalizedGridPoint(x: 0.5, y: 0.5)
        keys.heldButton = .secondary
        frame.freeMode = .init(keys, origin: origin)
        let held = labels(frame).map(\.string)
        #expect(held.contains("2") && held.contains("HOLDING"))
        keys.heldDirections = [.up, .left]
        frame.freeMode = .init(keys, origin: origin)
        let dragged = labels(frame).map(\.string)
        #expect(dragged.contains("◇") && dragged.contains("DRAGGING"))
        keys.heldButton = nil
        frame.freeMode = .init(keys, origin: origin)
        #expect(labels(frame).contains { $0.string == "↖" })
    }

    @Test func selectedQuickControlHasOutlineAndSearchWordsStayIntact() {
        var frame = initial(width: 800, height: 480)
        frame.quickMode = .init(statusFragments: [.state("Delete and Return"), .instruction("Delete to go back"),
                                                  .state("Click", instructionPrefix: "Return: ")],
            hints: [.init(text: "A", position: .init(x: 0.3, y: 0.4), selected: true,
                          control: .init(frame: .init(x: 0.4, y: 0.4, width: 0.2, height: 0.08),
                                         point: .init(x: 0.5, y: 0.44)))])
        #expect(labels(frame).map(\.string) == ["A", "Delete and Return · Backspace to go back · Enter: Click"])
        let list = LinuxCoreDrawList.commands(for: frame)
        #expect(list.contains { command in
            if case .strokeRoundedRect(let box, _, _, _) = command { return box.width == 162 }
            return false
        })
    }
}
