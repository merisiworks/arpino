@testable import ArpinoCore
import Foundation
import Testing

extension OverlayQuickHint {
    /// The label on the desktop, in the window that it belongs to.
    func frame(in window: DesktopRect) -> DesktopRect {
        let width = size.width(of: text)
        return DesktopRect(
            x: window.x + position.x * window.width - width / 2,
            y: window.y + position.y * window.height - size.height / 2, width: width, height: size.height)
    }
}

/// Which control a label means must be clear from its place alone.
@Suite("The places of the labels on their controls")
struct QuickModeLabelPlacesTests {
    /// What the space around the controls allows.
    enum Outcome { case allInTheMiddle, allOnTheirControl, someWithALine, someWithoutALabel }

    struct Scene: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let controls: [DesktopRect]
        var role = TargetControlRole.button
        let labels: Outcome

        /// `columns` controls in a row, and `rows` rows.
        static func field(
            _ name: String, _ columns: Int, by rows: Int, size: (Double, Double), pitch: (Double, Double),
            role: TargetControlRole = .button, labels: Outcome
        ) -> Scene {
            Scene(testDescription: name, controls: (0..<(rows * columns)).map { index in
                DesktopRect(x: 200 + Double(index % columns) * pitch.0, y: 200 + Double(index / columns) * pitch.1,
                            width: size.0, height: size.1)
            }, role: role, labels: labels)
        }
    }

    private static let scenes: [Scene] = [
        Scene(testDescription: "three buttons close together", controls: [
            .init(x: 88, y: 8, width: 24, height: 24), .init(x: 118, y: 8, width: 24, height: 24),
            .init(x: 118, y: 36, width: 24, height: 24),
        ], labels: .allInTheMiddle),
        Scene(testDescription: "the buttons of a window", controls: (0..<3).map {
            DesktopRect(x: 7 + 20 * Double($0), y: 6, width: 14, height: 14)
        }, labels: .allInTheMiddle),
        Scene(testDescription: "a large control with a button in it", controls: [
            .init(x: 100, y: 100, width: 600, height: 30), .init(x: 440, y: 105, width: 20, height: 20),
        ], labels: .allInTheMiddle),
        .field("a toolbar", 24, by: 1, size: (28, 28), pitch: (30, 0), labels: .allInTheMiddle),
        .field("a month", 7, by: 6, size: (26, 26), pitch: (28, 28), labels: .allInTheMiddle),
        .field("a list of low rows", 1, by: 24, size: (300, 18), pitch: (0, 18), role: .selectableItem,
               labels: .allInTheMiddle),
        .field("tiny buttons in a row", 12, by: 1, size: (14, 14), pitch: (16, 0), labels: .allOnTheirControl),
        .field("small buttons with two keys", 20, by: 1, size: (20, 20), pitch: (24, 0), labels: .allOnTheirControl),
        .field("links in a very tight list", 1, by: 24, size: (120, 12), pitch: (0, 14), labels: .allOnTheirControl),
        .field("short links in a tight list", 1, by: 14, size: (24, 14), pitch: (0, 16), labels: .allOnTheirControl),
        .field("two arrows of a stepper", 1, by: 2, size: (13, 11), pitch: (0, 11), labels: .allOnTheirControl),
        .field("very low controls in a pile", 1, by: 6, size: (12, 8), pitch: (0, 9), labels: .allOnTheirControl),
        .field("a small field of colors", 3, by: 3, size: (12, 12), pitch: (14, 14), labels: .someWithALine),
        .field("a large field of colors", 11, by: 11, size: (12, 12), pitch: (14, 14), labels: .someWithoutALabel),
    ]

    @Test("A label covers more of its own control than of any other one, or a straight line leads to its control",
          arguments: scenes)
    func placesAreClear(scene: Scene) throws {
        let candidates = scene.controls.enumerated().map { index, frame in
            TargetCandidate(token: .init(requestGeneration: quickGeneration, ordinal: UInt32(index)), role: scene.role,
                            frame: frame)
        }
        let hints = try quickCatalog(candidates).hints
        #expect(hints.count == scene.controls.count)
        let labels = QuickModeLabelPlaces(for: hints, in: quickScope, avoiding: nil).labels
        let labeled = zip(hints, labels).compactMap { hint, label in label.map { (hint, $0) } }

        var lineCount = 0
        for (index, (hint, label)) in labeled.enumerated() {
            #expect(label.text == hint.labelText)
            let place = label.frame(in: quickScope), point = hint.advisoryActionPoint
            #expect(place.x >= 1 && place.y >= 1 && place.maxX <= 999 && place.maxY <= 799)
            let others = hints.filter { $0 != hint }
            for other in others {
                #expect(!place.contains(other.advisoryActionPoint), "\(label.text) lies on \(other.labelText)")
            }
            let reach = place.insetBy(dx: -1.99, dy: -1.99)
            for (_, other) in labeled[..<index] {
                #expect(other.frame(in: quickScope).intersection(reach) == nil, "\(label.text) touches \(other.text)")
            }

            // A control that contains the point lies under this one, so the label always lies on both.
            let covered = others.map(\.visibleFrame).filter { !$0.contains(point) }
                .compactMap { place.intersection($0) }.map { $0.width * $0.height }
            if let own = place.intersection(hint.visibleFrame) {
                #expect(covered.allSatisfy { $0 < own.width * own.height }, "\(label.text) lies on another control")
            } else {
                lineCount += 1
                #expect(covered.isEmpty, "\(label.text) lies on another control")
                let line = line(from: place, to: point)
                #expect(line.width < 2 || line.height < 2, "The line of \(label.text) is not straight")
                for (_, other) in labeled where other != label {
                    #expect(other.frame(in: quickScope).intersection(line) == nil,
                            "The line of \(label.text) crosses \(other.text)")
                }
            }
        }
        let areInTheMiddle = labeled.allSatisfy { hint, label in
            let place = label.frame(in: quickScope), point = hint.advisoryActionPoint
            return abs(place.x + place.width / 2 - point.x) < 0.001 && abs(place.y + place.height / 2 - point.y) < 0.001
        }
        let outcome: Outcome = labeled.count < hints.count ? .someWithoutALabel : lineCount > 0 ? .someWithALine
            : areInTheMiddle ? .allInTheMiddle : .allOnTheirControl
        #expect(outcome == scene.labels)
    }

    /// One point wide, from the middle of the label.
    private func line(from label: DesktopRect, to point: DesktopPoint) -> DesktopRect {
        let middle = DesktopPoint(x: label.x + label.width / 2, y: label.y + label.height / 2)
        return DesktopRect(
            x: min(point.x, middle.x), y: min(point.y, middle.y), width: abs(point.x - middle.x),
            height: abs(point.y - middle.y)
        ).insetBy(dx: -0.5, dy: -0.5)
    }

    @Test("Three buttons that are close together have their labels in the middle, not on each other")
    func threeButtons() throws {
        let catalog = try quickCatalog([(100, 20), (122, 20), (122, 42)].enumerated().map { index, middle in
            quickButton(UInt32(index), .init(x: middle.0 - 10, y: middle.1 - 10, width: 20, height: 20))
        })
        let labels = QuickModeLabelPlaces(for: catalog.hints, in: quickScope, avoiding: nil).labels
        #expect(labels.map { $0?.size } == [.small, .small, .small])
        for (hint, label) in zip(catalog.hints, labels) {
            let place = try #require(label).frame(in: quickScope)
            #expect(place.x + place.width / 2 == hint.advisoryActionPoint.x)
            #expect(place.y + place.height / 2 == hint.advisoryActionPoint.y)
        }
    }

    @Test("Labels with enough room keep their usual size, also next to a crowd of other controls")
    func usualSize() throws {
        let crowd = (0..<4).map { DesktopRect(x: 100 + 24 * Double($0), y: 100, width: 24, height: 24) }
        let others = [DesktopRect(x: 100, y: 130, width: 80, height: 30),
                      DesktopRect(x: 300, y: 100, width: 24, height: 24)]
        let hints = try quickCatalog((crowd + others).enumerated().map { quickButton(UInt32($0), $1) }).hints
        let labels = QuickModeLabelPlaces(for: hints, in: quickScope, avoiding: nil).labels
        #expect(labels.map { $0?.size } == hints.map { crowd.contains($0.visibleFrame) ? .small : .regular })
    }

    @Test("The label of a small control is small, so that the outline around the chosen control stays visible",
          arguments: [10.0, 14, 19, 20, 28], [10.0, 14, 28, 35, 36, 200])
    func outlineStaysVisible(height: Double, width: Double) throws {
        // Seventeen controls: the last ones have labels with two keys, which are the widest.
        let hints = try quickCatalog((0..<17).map { index in
            quickButton(index, .init(x: 100 + 300 * Double(index % 3), y: 60 + 100 * Double(index / 3),
                                     width: width, height: height))
        }).hints
        let labels = QuickModeLabelPlaces(for: hints, in: quickScope, avoiding: nil).labels
        for (hint, label) in zip(hints, labels) {
            let label = try #require(label), place = label.frame(in: quickScope)
            // The outline has two points of room around the control and is two points wide.
            let outline = hint.visibleFrame.insetBy(dx: -4, dy: -4)
            #expect(place.height < outline.height || place.width < outline.width)
            #expect((label.size == .regular) == (width >= 20 && height >= 16 && (height >= 20 || width >= 36)))
        }
    }

    @Test("256 labels find a place in a window without touching each other or its edges")
    func manyLabels() throws {
        let hints = try quickCatalog(quickButtons(256)).hints
        let places = QuickModeLabelPlaces(for: hints, in: quickScope, avoiding: nil)
        #expect(places.loss == (0, 0) && places.labels.compactMap { $0?.text } == hints.map(\.labelText))
        for (hint, label) in zip(hints, places.labels) {
            let place = try #require(label).frame(in: quickScope), control = hint.visibleFrame
            #expect(abs(place.x + place.width / 2 - (control.x + control.width / 2)) < 0.001)
            #expect(abs(place.y + place.height / 2 - (control.y + control.height / 2)) < 0.001)
        }
    }
}
