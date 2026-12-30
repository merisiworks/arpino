@testable import ArpinoCore
import Testing

/// A label in the middle of a wide control would hide its name. So it goes to the right end, where there is mostly
/// room.
@Suite("The labels of wide controls")
struct QuickModeLabelEndTests {
    // MARK: Which controls

    @Test("The label ends near the right end of a wide control, and lies on the point of the click on any other one",
          arguments: [
        (.selectableItem, 240, 28, 228), (.button, 72, 22, 66), (.textField, 400, 28, 388),
        (.button, 71, 22, nil),                                         // too narrow
        (.button, 101, 50, 92.583), (.button, 99, 50, nil),             // less than twice as wide as high
        (.selectableItem, 300, 79, 288), (.selectableItem, 300, 80, nil),
        // One line of text fills a link. A higher link has room around its text.
        (.link, 120, 20, 120), (.link, 120, 30, 110),
        // A person looks for the label near the name, and not at the other end of the window.
        (.selectableItem, 401, 28, 300), (.textField, 1_000, 28, 300), (.link, 401, 20, 300),
        // The title of a tab stands in its middle.
        (.radioButton, 401, 28, 389),
        // The label of a slider shows where the click goes, because the click sets the slider to that place.
        (.slider, 240, 20, nil), (.stepper, 240, 28, 228),
    ] as [(TargetControlRole, Double, Double, Double?)])
    func labelEnd(role: TargetControlRole, width: Double, height: Double, end: Double?) {
        let frame = DesktopRect(x: 1_000, y: 500, width: width, height: height)
        let middle = DesktopPoint(x: 1_000 + width / 2, y: 500 + height / 2)
        let found = role.labelEnd(in: frame, clickAt: middle)
        #expect(found.map { ($0 * 1_000).rounded() / 1_000 } == end.map { 1_000 + $0 })
        // Then only the point is certain to belong to the control.
        #expect(role.labelEnd(in: frame, clickAt: DesktopPoint(x: middle.x, y: middle.y + 2)) == nil)
    }

    // MARK: Where the label lies

    /// A list with rows of 300 points. Their middle is at 250, and their labels end at 388.
    private func row(_ number: UInt32, y: Double, height: Double = 28) -> TargetCandidate {
        let frame = DesktopRect(x: 100, y: y, width: 300, height: height)
        let click = DesktopPoint(x: 250, y: y + height / 2)
        return TargetCandidate(
            token: TargetCandidateToken(requestGeneration: quickGeneration, ordinal: number), role: .selectableItem,
            frame: frame, point: click, labelEnd: TargetControlRole.selectableItem.labelEnd(in: frame, clickAt: click))
    }

    /// The labels on the desktop, by the number of the control.
    private func labels(_ controls: [TargetCandidate]) throws -> [UInt32: DesktopRect] {
        let hints = try quickCatalog(controls).hints
        let labels = QuickModeLabelPlaces(for: hints, in: quickScope, avoiding: nil).labels
        return Dictionary(uniqueKeysWithValues: zip(hints, labels).compactMap { hint, label in
            label.map { (hint.candidate.token.ordinal, $0.frame(in: quickScope)) }
        })
    }

    @Test("In a list, all labels end at the same place", arguments: [18.0, 28])
    func column(height: Double) throws {
        let labels = try labels((0..<24).map { row($0, y: 100 + Double($0) * height, height: height) })
        #expect(labels.count == 24)
        #expect(labels.values.allSatisfy { abs($0.maxX - 388) < 0.001 })
        #expect(labels.values.allSatisfy { $0.height == (height < 24 ? 16 : 24) })
    }

    @Test("If the edge of the window cuts off the last row, the labels of the other rows stay as they are",
          arguments: [8.0, 9, 14, 20, 27])
    func lastRow(rest: Double) throws {
        let top = 800 - rest - 10 * 28
        let labels = try labels(
            (0..<10).map { row($0, y: top + Double($0) * 28) } + [row(10, y: 800 - rest, height: rest)])
        #expect(labels.count == 11)
        #expect((0..<10).allSatisfy { labels[$0]?.maxX == 388 && labels[$0]?.height == 24 })
    }

    @Test("The label of a row lies before the buttons at the end of the row", arguments: [
        ([372], 368), ([372, 346], 342), ([200], 388),
        // Before this one there is only the name.
        ([256], 262),
    ])
    func buttonsAtTheEnd(buttons: [Double], end: Double) throws {
        let inTheRow = buttons.enumerated().map { index, x in
            quickButton(UInt32(index) + 1, DesktopRect(
                x: x, y: 104, width: x == 256 ? 140 : 20, height: 20))
        }
        let labels = try labels([row(0, y: 100)] + inTheRow)
        #expect(labels.count == buttons.count + 1)
        #expect(abs(try #require(labels[0]).maxX - end) < 0.001)
    }

    @Test("A row that the edge of the window cuts off has its label in the window")
    func cutOff() throws {
        let labels = try labels([row(0, y: 0, height: 10), row(1, y: 790, height: 10)])
        #expect(abs(try #require(labels[0]).y - 1) < 0.001)
        #expect(abs(try #require(labels[1]).maxY - 799) < 0.001)
    }
}
