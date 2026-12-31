@testable import ArpinoCore
@testable import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Testing

struct LinuxLoupeTests {
    @Test func stillPictureRequestsDamageBeforeItExpires() {
        let start: UInt64 = 3_600_000_000_000
        var refresh = LinuxLoupeRefresh(start: start)
        #expect(refresh.deadline == start + 100_000_000)
        let first = start + 120_000_000
        #expect(refresh.step(now: first, sample: first) == .paint)
        #expect(refresh.deadline == first + 500_000_000)
        #expect(refresh.step(now: first + 499_000_000, sample: first) == .wait)
        #expect(refresh.step(now: first + 500_000_000, sample: first) == .request)
        #expect(refresh.deadline == first + 900_000_000)
        #expect(refresh.step(now: first + 501_000_000, sample: first) == .wait)
        let second = first + 530_000_000
        #expect(refresh.step(now: second, sample: second) == .paint)
        #expect(refresh.step(now: first + 900_000_000, sample: second) == .wait)
        #expect(refresh.deadline == second + 500_000_000)
        #expect(refresh.step(now: refresh.deadline, sample: second) == .request)
    }

    @Test func requestingAPictureCannotKeepADeadSourceAlive() {
        for sample in [UInt64(0), 150_000_000] {
            var refresh = LinuxLoupeRefresh(start: 0)
            let first = refresh.step(now: 150_000_000, sample: sample)
            #expect(first == (sample == 0 ? .wait : .paint))
            #expect(refresh.step(now: sample + 500_000_000, sample: sample) == .request)
            #expect(refresh.step(now: sample + 899_000_000, sample: sample) == .wait)
            #expect(refresh.deadline == sample + 900_000_000)
            #expect(refresh.step(now: sample + 900_000_000, sample: sample) == .restoreGrid)
        }
    }

    @Test func changingPicturesCannotExceedThirtySeconds() {
        var refresh = LinuxLoupeRefresh(start: 0)
        for time in stride(from: UInt64(100_000_000), to: 30_000_000_000, by: 250_000_000) {
            #expect(refresh.step(now: time, sample: time) == .paint)
            #expect(refresh.deadline <= 30_000_000_000)
        }
        #expect(refresh.deadline == 30_000_000_000)
        #expect(refresh.step(now: refresh.deadline, sample: refresh.deadline) == .restoreGrid)
    }

    @Test(arguments: [1.0, 1.5, 2.0])
    func loupeLeavesTheChosenSquareClearAndKeepsTheTarget(scale: Double) throws {
        let settings = LinuxProfile.defaults
        let display = DisplayDescriptor(id: 1, frame: .init(x: -1280, y: 100, width: 1280, height: 720),
                                        scaleFactor: scale)
        let theme = VisualTheme(settings.appearance, macOS: .init())
        let geometry = OverlayGeometry(display: display)
        var grid = GridEngine(keyMatrix: settings.runtime.gridKeys)
        func frame() -> OverlayFrame {
            OverlayFrame(presentationGeneration: 1, theme: theme, geometry: geometry, grid: grid.snapshot)
        }
        #expect(LinuxLoupePlan(frame(), magnification: 1.2) == nil)
        for key in ["A", "Y", "K"] {
            for next in ["A", "Y", "L"] {
                grid = GridEngine(keyMatrix: settings.runtime.gridKeys)
                _ = grid.handle(.selectionKey(key))
                #expect(LinuxLoupePlan(frame(), magnification: 2.5) == nil)
                _ = grid.handle(.selectionKey(next))
                let target = frame()
                for zoom in [1.1, 1.5, 2.5] {
                    let plan = try #require(LinuxLoupePlan(target, magnification: zoom))
                    let box = plan.destination, square = plan.source
                    #expect(box.x > 0 && box.maxX < 1280 * scale && box.y > 0 && box.maxY < 720 * scale)
                    #expect(box.y >= square.maxY || square.y >= box.maxY)
                    #expect(abs(box.width - square.width * zoom) <= 0.5)
                    #expect(abs(box.height - square.height * zoom) <= 0.5)
                    let labels = LinuxCoreDrawList.commands(for: target, loupe: plan).compactMap { item -> WindowsDrawRect? in
                        if case .text(let t) = item, t.string.count == 1 { return t.box }
                        return nil
                    }
                    #expect(labels.count == 16)
                    #expect(labels.allSatisfy { $0.y >= box.y && $0.x >= box.x && $0.maxX <= box.maxX && $0.maxY <= box.maxY })
                    #expect(frame() == target)
                }
                _ = grid.handle(.selectionKey("D"))
                #expect(LinuxLoupePlan(frame(), magnification: 2.5) == nil)
            }
        }
    }
}
