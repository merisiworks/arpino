import Foundation

/// Finds a clear place for the label of each control in a window.
///
/// A person must see at once which control a label means, and still read the name of the control. So a label lies on
/// its own control: at the right end of a wide one, in the middle of any other, or a bit beside this place if the
/// controls are close together. Where that is not possible, it lies on no other control, and the overlay draws a
/// straight line from it to the point of the click. A control without such a place gets no label.
struct QuickModeLabelPlaces {
    /// The free space around each label.
    private static let gap = 2.0

    private let hints: [QuickModeHint]
    private let window: DesktopRect
    /// Where labels can lie. The edge of the window cuts off everything else.
    private let room: DesktopRect
    /// What the status text covers. Nil if it stands outside the window.
    private let status: DesktopRect?
    private var sizes: [OverlayQuickHint.Size]
    /// Where each label lies if no other one is near.
    private var homes: [DesktopRect]
    /// Where the labels lie. Nil without a place.
    private var places: [DesktopRect?]
    /// One for each label that does not lie on its control.
    private var lines: [DesktopRect] = []

    init(for hints: [QuickModeHint], in window: DesktopRect, avoiding status: DesktopRect?) {
        self.hints = hints
        self.window = window
        self.status = status
        room = window.insetBy(dx: 1, dy: 1)
        sizes = hints.map(Self.usualSize)
        homes = []
        places = hints.map { _ in nil }
        homes = hints.indices.map(home)

        shrinkWhereTight()
        let crowds = crowds()
        // A label that needs to share its place with no other one comes first, so that no other label takes it.
        for crowd in crowds where crowd.count == 1 && isClear(homes[crowd[0]], for: crowd[0]) {
            places[crowd[0]] = homes[crowd[0]]
        }
        for crowd in crowds where places[crowd[0]] == nil { share(crowd) }
        for index in hints.indices where places[index] == nil { putAside(index) }
    }

    // MARK: Result

    /// In the order of the controls. Nil for a control without a label.
    var labels: [OverlayQuickHint?] {
        func part(_ point: DesktopPoint) -> NormalizedGridPoint {
            NormalizedGridPoint(x: (point.x - window.x) / window.width, y: (point.y - window.y) / window.height)
        }
        return hints.indices.map { index in
            let hint = hints[index]
            return places[index].map { place in
                OverlayQuickHint(
                    text: hint.labelText, position: part(place.center), selected: false, size: sizes[index],
                    control: .init(frame: hint.visibleFrame.part(of: window), point: part(hint.advisoryActionPoint)))
            }
        }
    }

    /// How far this is from a label on every control. A missing label is worse than one with a line.
    var loss: (missing: Int, aside: Int) { (places.count { $0 == nil }, lines.count) }

    // MARK: Homes and sizes

    private func home(of index: Int) -> DesktopRect {
        let hint = hints[index], point = hint.advisoryActionPoint
        let width = sizes[index].width(of: hint.labelText), height = sizes[index].height
        func place(from left: Double) -> DesktopRect {
            DesktopRect(
                x: max(min(left, room.maxX - width), room.x),
                y: max(min(point.y - height / 2, room.maxY - height), room.y), width: width, height: height)
        }
        let middle = place(from: point.x - width / 2)
        guard let end = hint.candidate.labelEnd else { return middle }
        var left = end - width
        let leftmost = min(left, middle.x)
        // A row can have buttons at its end. Its label lies before them, if there is room.
        while left >= leftmost, let button = hints.first(where: {
            $0.candidate != hint.candidate && hint.visibleFrame.contains($0.advisoryActionPoint)
                && $0.visibleFrame.intersection(place(from: left)) != nil
        }) { left = button.visibleFrame.x - 4 - width }
        return left >= leftmost ? place(from: left) : middle
    }

    /// The label of a small control is small, so that it does not hide the outline of the control when that is chosen.
    /// The one of a low row is small too, so that it does not reach into the next row.
    private static func usualSize(of hint: QuickModeHint) -> OverlayQuickHint.Size {
        let control = hint.visibleFrame
        let isSmall = control.width < 20 || control.height < 20 && control.width < 36
        let isLow = control.height < (hint.candidate.role == .selectableItem ? 24 : 16)
        return isSmall || isLow ? .small : .regular
    }

    /// Labels that would touch another one, the status or the edge of the window get the small size. The labels next to
    /// them on controls of the same height get it too, so that a row of buttons or a list looks even.
    private mutating func shrinkWhereTight() {
        let usual = homes
        var tight = hints.indices.filter { index in
            !hasRoom(usual[index])
                || neighbors(of: index, in: usual, within: Self.gap).contains { !isRest($0, nextTo: index) }
        }
        while let index = tight.popLast() {
            guard sizes[index] != .small else { continue }
            sizes[index] = .small
            homes[index] = home(of: index)
            tight += neighbors(of: index, in: usual, within: 8).filter {
                abs(hints[$0].visibleFrame.height - hints[index].visibleFrame.height) < 1
            }
        }
    }

    /// Whether the edge of the window cuts off this control, mostly the last row of a list. The labels before it keep
    /// their size, or it would change in the whole list while a person scrolls.
    private func isRest(_ index: Int, nextTo other: Int) -> Bool {
        let rest = hints[index].visibleFrame
        return (rest.y <= window.y || rest.maxY >= window.maxY) && rest.height < hints[other].visibleFrame.height
    }

    private func neighbors(of index: Int, in rects: [DesktopRect], within distance: Double) -> [Int] {
        let reach = rects[index].insetBy(dx: -distance, dy: -distance)
        return rects.indices.filter { $0 != index && rects[$0].intersection(reach) != nil }
    }

    // MARK: On the control

    /// The controls in groups. At its home, each label of a group would touch another one of it.
    private func crowds() -> [[Int]] {
        var crowds: [[Int]] = [], seen: Set<Int> = []
        for index in hints.indices where seen.insert(index).inserted {
            var crowd = [index], next = 0
            while next < crowd.count {
                crowd += neighbors(of: crowd[next], in: homes, within: Self.gap).filter { seen.insert($0).inserted }
                next += 1
            }
            crowds.append(crowd.sorted())
        }
        return crowds
    }

    /// In a list, every second label can stay at its home while the others move to the side. In a row of small buttons,
    /// all labels must move a bit, up and down in turn. This takes the way that finds more places.
    private mutating func share(_ crowd: [Int]) {
        let ways = [true, false].map { homeComesFirst in
            var way = self
            for index in crowd {
                let beside = placesBesideHome(index), home = homes[index]
                way.places[index] = (homeComesFirst ? [home] + beside : beside + [home])
                    .first { way.isClear($0, for: index) }
            }
            return way
        }
        self = ways[1].loss.missing < ways[0].loss.missing ? ways[1] : ways[0]
    }

    /// Step by step to each side, as long as the label still lies on its control. The place that covers most of the
    /// control comes first.
    private func placesBesideHome(_ index: Int) -> [DesktopRect] {
        let home = homes[index], control = hints[index].visibleFrame
        let across = (home.width + Self.gap) / 2, down = (home.height + Self.gap) / 2
        var places: [(place: DesktopRect, covered: Double, distance: Double)] = []
        for (x, y) in [(0, -down), (0, down), (-across, 0), (across, 0)] {
            var place = home.moved(x: x, y: y)
            while let part = place.intersection(control), part.width >= min(4, control.width),
                  part.height >= min(4, control.height) {
                places.append((place, part.width * part.height, abs(place.x - home.x) + abs(place.y - home.y)))
                place = place.moved(x: x, y: y)
            }
        }
        return places.enumerated().sorted { first, second in
            (-first.element.covered, first.element.distance, first.offset)
                < (-second.element.covered, second.element.distance, second.offset)
        }.map(\.element.place)
    }

    /// Whether a label at this place can only mean its own control. It covers no point where the click on another
    /// control would go. If it does not lie on its own point either, it also covers no other control as much as its
    /// own.
    private func isClear(_ place: DesktopRect, for index: Int) -> Bool {
        guard isFree(place) else { return false }
        let control = hints[index].visibleFrame, covered = place.commonArea(with: control)
        let isOnItsPoint = place.contains(hints[index].advisoryActionPoint)
        return hints.indices.allSatisfy { other in
            guard other != index else { return true }
            return !place.contains(hints[other].advisoryActionPoint)
                && (isOnItsPoint || liesOver(other, index)
                    || place.commonArea(with: hints[other].visibleFrame) < covered)
        }
    }

    // MARK: Beside the control

    /// Puts the label above, below or beside its control, as near as possible.
    private mutating func putAside(_ index: Int) {
        let control = hints[index].visibleFrame, point = hints[index].advisoryActionPoint, home = homes[index]
        let middle = home.moved(x: point.x - home.center.x, y: point.y - home.center.y)
        var sides: [(_ distance: Double) -> DesktopRect] = [
            { middle.moved(x: 0, y: control.y - $0 - middle.maxY) },
            { middle.moved(x: 0, y: control.maxY + $0 - middle.y) },
            { middle.moved(x: control.x - $0 - middle.maxX, y: 0) },
            { middle.moved(x: control.maxX + $0 - middle.x, y: 0) },
        ]
        for distance in stride(from: 4.0, through: 100, by: 8) {
            // Something that lies across the line also does so at every larger distance.
            sides.removeAll { !isFree(line: line(from: $0(distance), to: point)) }
            for place in sides.map({ $0(distance) }) where isFree(place) && !isOnAnotherControl(place, index) {
                places[index] = place
                lines.append(line(from: place, to: point))
                return
            }
        }
    }

    /// The line from the edge of a label to the point, with a point of room on each side.
    private func line(from place: DesktopRect, to point: DesktopPoint) -> DesktopRect {
        let x = min(max(point.x, place.x), place.maxX), y = min(max(point.y, place.y), place.maxY)
        return DesktopRect(
            x: min(x, point.x), y: min(y, point.y), width: abs(x - point.x), height: abs(y - point.y)
        ).insetBy(dx: -1, dy: -1)
    }

    private func isOnAnotherControl(_ place: DesktopRect, _ index: Int) -> Bool {
        hints.indices.contains { other in
            other != index && !liesOver(other, index) && place.intersection(hints[other].visibleFrame) != nil
        }
    }

    private func isFree(line: DesktopRect) -> Bool {
        status?.intersection(line) == nil && !places.contains { $0?.intersection(line) != nil }
            && !lines.contains { $0.intersection(line) != nil }
    }

    // MARK: Room

    /// Whether the other control contains the point of this one, like a row of a list with a button in it. A label on
    /// the button then always lies on the row too.
    private func liesOver(_ other: Int, _ index: Int) -> Bool {
        hints[other].visibleFrame.contains(hints[index].advisoryActionPoint)
    }

    private func hasRoom(_ place: DesktopRect) -> Bool {
        place.x >= room.x && place.y >= room.y && place.maxX <= room.maxX && place.maxY <= room.maxY
            && status?.intersection(place) == nil
    }

    private func isFree(_ place: DesktopRect) -> Bool {
        let reach = place.insetBy(dx: -Self.gap, dy: -Self.gap)
        return hasRoom(place) && !places.contains { $0?.intersection(reach) != nil }
            && !lines.contains { $0.intersection(place) != nil }
    }
}

private extension DesktopRect {
    var center: DesktopPoint { DesktopPoint(x: x + width / 2, y: y + height / 2) }

    func moved(x: Double, y: Double) -> DesktopRect {
        DesktopRect(x: self.x + x, y: self.y + y, width: width, height: height)
    }

    func commonArea(with other: DesktopRect) -> Double { intersection(other).map { $0.width * $0.height } ?? 0 }
}
