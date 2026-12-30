@testable import ArpinoCore
import Testing

private func display(
    _ id: UInt32, x: Double, y: Double, width: Double = 1_200, height: Double = 900, mirrorGroupID: UInt64? = nil
) -> DisplayDescriptor {
    DisplayDescriptor(
        id: id, frame: DesktopRect(x: x, y: y, width: width, height: height), mirrorGroupID: mirrorGroupID)
}

private func snapshot(_ displays: [DisplayDescriptor], main: UInt32? = nil) -> DisplaySnapshot {
    DisplaySnapshot(generation: 1, displays: displays, mainDisplayID: main)
}

@Test("The displays go from left to right, and then from top to bottom")
func displayOrder() {
    let displays = snapshot([
        display(4, x: 1_920, y: -160), display(3, x: 0, y: 900), display(2, x: 0, y: 0), display(1, x: -1_280, y: 0),
    ])
    #expect(displays.displays.map(\.id) == [1, 2, 3, 4])
}

@Test("Displays that show the same picture count as one")
func mirroredDisplays() {
    // The display 88 stands alone. Only by chance, its number is the one of the picture.
    let displays = snapshot([
        display(8_102, x: 0, y: 0, mirrorGroupID: 88), display(88, x: -1_200, y: 0),
        display(8_101, x: 0, y: 0, mirrorGroupID: 88),
    ], main: 8_102)
    #expect(displays.displays.map(\.id) == [88, 8_101])
    #expect(displays.mainDisplay?.id == 8_101)
    #expect(displays.display(at: DesktopPoint(x: 10, y: 10))?.id == 8_101)
}

@Test("The display is the one at the pointer. If the pointer is on none, it is the main display")
func displayAtPointer() {
    let displays = snapshot([display(1, x: -1_280, y: 0, width: 1_280), display(2, x: 0, y: 0)], main: 2)
    #expect(displays.display(at: DesktopPoint(x: -1_280, y: 0))?.id == 1)
    #expect(displays.display(at: DesktopPoint(x: -0.5, y: 100))?.id == 1)
    #expect(displays.display(at: DesktopPoint(x: 0, y: 100))?.id == 2)
    #expect(displays.display(at: DesktopPoint(x: 5_000, y: 100))?.id == 2)
    #expect(displays.display(at: DesktopPoint(x: .nan, y: 100))?.id == 2)
    #expect(displays.display(at: nil)?.id == 2)

    #expect(snapshot(displays.displays).mainDisplay?.id == 1)
    #expect(snapshot([]).display(at: DesktopPoint(x: 0, y: 0)) == nil)
}

@Test("After the last display comes the first")
func nextDisplay() {
    let displays = snapshot([display(1, x: 0, y: 0), display(2, x: 1_200, y: 0), display(3, x: 2_400, y: 0)])
    func order(_ direction: DisplayCycleDirection) -> [UInt32?] {
        displays.displays.map { displays.display(after: $0, direction)?.id }
    }
    #expect(order(.next) == [2, 3, 1])
    #expect(order(.previous) == [3, 1, 2])
    #expect(displays.display(after: display(9, x: 0, y: 0), .next) == nil)

    let single = display(1, x: 0, y: 0)
    #expect(snapshot([single]).display(after: single, .next) == nil)
}

@Test("A display without a sensible size or scale cannot be used")
func validDisplays() {
    let frame = DesktopRect(x: 0, y: 0, width: 200, height: 200)
    let empty = DesktopRect(x: 0, y: 0, width: 0, height: 0)
    #expect(DisplayDescriptor(id: 1, frame: frame).isValid)
    #expect(!DisplayDescriptor(id: 1, frame: frame, scaleFactor: 0).isValid)
    #expect(!DisplayDescriptor(id: 1, frame: frame, scaleFactor: .infinity).isValid)
    #expect(!DisplayDescriptor(id: 1, frame: frame, screenFrame: empty).isValid)
    #expect(!DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 36, height: 200)).isValid)
}
