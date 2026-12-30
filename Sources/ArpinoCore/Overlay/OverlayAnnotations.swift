/// Free Mode as a frame shows it.
public struct OverlayFreeMode: Equatable, Sendable {
    public let keys: FreeModeHeldKeys
    /// The key is down that clicks and closes the mode when it comes up.
    let clicksOnRelease: Bool
    /// The mark: where the mode opened, or where the button went down that is held now. Nil if there is none.
    public let origin: NormalizedGridPoint?
    /// What the keys do, for the status.
    let keyHint: String?
    /// Nil if the mode stays open without a key.
    let closesAfterSeconds: Double?

    public init(
        _ keys: FreeModeHeldKeys,
        clicksOnRelease: Bool = false,
        origin: NormalizedGridPoint? = nil,
        keyHint: String? = nil,
        closesAfterSeconds: Double? = nil
    ) {
        self.keys = keys
        self.clicksOnRelease = clicksOnRelease
        self.origin = origin
        self.keyHint = keyHint
        self.closesAfterSeconds = closesAfterSeconds
    }

    /// `exitKey` clicks and closes the mode. Nil if no key can do that now.
    static func keyHint(for keys: FreeModeKeys, exitKey: String? = nil) -> String {
        func names(_ jobs: [FreeModeJob], separator: String = " ") -> String {
            let names = jobs.map(keys.name(of:))
            // Some names have a space themselves, such as "Page Up".
            return names.joined(separator: names.allSatisfy { !$0.contains(" ") } ? separator : ", ")
        }
        // In the order in which everybody says "WASD".
        let moves: [FreeModeJob] = [.move(.up), .move(.left), .move(.down), .move(.right)]
        let areLetters = moves.allSatisfy { keys.name(of: $0).count == 1 }
        return ([
            "\(names(moves, separator: areLetters ? "" : " ")) to move",
            "\(names([.scroll(.up), .scroll(.down)])) to scroll",
            "\(names([.scroll(.left), .scroll(.right)])) to scroll sideways",
            "\(names(FreeModeSpeedModifier.allCases.map(FreeModeJob.speed))) for speed",
            "\(names(PointerButton.allCases.map(FreeModeJob.button))) for the buttons",
        ] + (exitKey.map { ["\(KeyLegends.name(of: $0)) to click and close"] } ?? [])
            + ["\(KeyLegends.name(of: GridKeys.backToGrid)) for the grid"]).joined(separator: " · ")
    }
}

/// A corner of the window.
public enum OverlayCorner: Equatable, Sendable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    public var isTop: Bool { self == .topLeft || self == .topRight }
    public var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

/// One Quick Mode label.
public struct OverlayQuickHint: Equatable, Sendable {
    /// Layout and drawing share these sizes, so labels never collide on screen.
    public enum Size: Equatable, Sendable {
        case regular
        /// For small controls, and where controls are close together.
        case small

        public var height: Double { self == .regular ? 24 : 16 }

        /// Only what the letters need, so that the title of a button stays readable around its label.
        public func width(of text: String) -> Double {
            self == .regular ? 14 + 10 * Double(text.count) : 12 + 6 * Double(text.count)
        }
    }

    /// The control that a label means, as a part of the window.
    public struct Control: Equatable, Sendable {
        public let frame: NormalizedGridRect
        /// Where the click goes.
        public let point: NormalizedGridPoint

        public init(frame: NormalizedGridRect, point: NormalizedGridPoint) {
            self.frame = frame
            self.point = point
        }
    }

    public let text: String
    public let position: NormalizedGridPoint
    public var selected: Bool
    public let size: Size
    /// Nil for the label of an area.
    public let control: Control?

    public init(
        text: String, position: NormalizedGridPoint, selected: Bool, size: Size = .regular,
        control: Control? = nil
    ) {
        self.text = text
        self.position = position
        self.selected = selected
        self.size = size
        self.control = control
    }
}

public struct OverlayQuickModeAnnotation: Equatable, Sendable {
    public let statusFragments: [OverlayStatusFragment]
    public let hints: [OverlayQuickHint]
    public let statusPlace: OverlayStatusCard.Place
    /// Each label then means a part of the window: one of four times four areas.
    public let showsAreas: Bool
    /// Set when a search by name chose these labels. The presenter asks it at the moment the frame shows, and shows
    /// nothing if names may no longer be used.
    public let nameGuard: QuickModeNameGuard?

    public var mayBeShown: Bool { nameGuard?.permits() ?? true }

    public init(
        statusFragments: [OverlayStatusFragment],
        hints: [OverlayQuickHint],
        statusPlace: OverlayStatusCard.Place = .inside(.bottomRight),
        showsAreas: Bool = false,
        nameGuard: QuickModeNameGuard? = nil
    ) {
        self.statusFragments = statusFragments
        self.hints = hints
        self.statusPlace = statusPlace
        self.showsAreas = showsAreas
        self.nameGuard = nameGuard
    }
}

/// Continuous Grid while the repeat key is down: where its release clicks again.
public struct OverlayGridRepeatAnnotation: Equatable, Sendable {
    public let target: NormalizedGridPoint
    public let action: PointerAction
    let keyName: String

    public init(target: NormalizedGridPoint, action: PointerAction, keyName: String) {
        self.target = target
        self.action = action
        self.keyName = keyName
    }

    var statusFragments: [OverlayStatusFragment] {
        [.state("Repeat: \(action.name)"), .state("Release \(keyName) to click"), .close()]
    }
}
