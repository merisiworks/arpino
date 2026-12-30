import Testing
@testable import ArpinoCore

/// Nobody has to wait for Arpino. Some people type faster than the overlay can follow, their keys overlap, or a macro
/// sends a key every millisecond. The result must be the same as if they typed slowly.
@Suite("Fast typing")
struct FastTypingTests {
    /// Keys that a person types one after the other, and where they begin.
    struct Typing: Sendable, CustomTestStringConvertible {
        enum Start { case grid, windowGrid, freeMode, quickMode }

        let start: Start
        let keys: [String]
        var settings = RuntimeSettings.testing
        var testDescription: String { keys.joined(separator: " ") }

        init(_ start: Start, _ keys: String, _ settings: RuntimeSettings = .testing) {
            (self.start, self.keys, self.settings) = (start, keys.split(separator: " ").map(String.init), settings)
        }

        /// With Hold, the second press of the drag key lasts until the end.
        func events(_ hands: Hands) -> [KeyEvent] {
            var events: [KeyEvent] = [], down: [String] = []
            let holdsItem = settings.dragControl?.gesture == .hold
            var held: String?
            func letGo() {
                events += down.map { .up($0) }
                down = []
            }
            for (index, key) in keys.enumerated() {
                if hands == .oneKeyAtATime || down.contains(key) { letGo() }
                events.append(.down(key))
                if holdsItem, key == "U", index > 0 {
                    held = key
                    letGo()
                } else if !down.isEmpty, hands.holdsTheKeyBefore(index) {
                    events.append(.up(key))
                    letGo()
                } else {
                    letGo()
                    down = [key]
                }
            }
            if let held { events.append(.up(held)) }
            letGo()
            return events
        }
    }

    /// How the presses and releases of neighboring keys mix.
    enum Hands: CaseIterable {
        case oneKeyAtATime
        /// Each key comes up only after the next one has gone down.
        case rolling
        /// Of two keys, the first one stays down while the second one is tapped.
        case firstHoldsSecond, secondHoldsThird

        /// The number says which key this is.
        func holdsTheKeyBefore(_ index: Int) -> Bool {
            switch self {
            case .oneKeyAtATime, .rolling: false
            case .firstHoldsSecond: !index.isMultiple(of: 2)
            case .secondHoldsThird: index.isMultiple(of: 2)
            }
        }
    }

    /// While one button key of Free Mode is held, the other ones do nothing. So those come one after the other.
    static let clicksInFreeMode: [Typing] = [
        .init(.freeMode, "Space Space"), .init(.freeMode, "Space R Q Space Space"), .init(.freeMode, "R R Return"),
        .init(.freeMode, "Space D Space J Space"), .init(.freeMode, "Space U D U"),
        .init(.freeMode, "Space U Return Space D U"), .init(.freeMode, "Space U G A S D U"),
    ]

    static let typings: [Typing] = [
        // One click
        .init(.grid, "A Y H"), .init(.grid, "A Y Delete S D"), .init(.grid, "PageDown V A Y H"),
        .init(.grid, "Space"), .init(.grid, "A Z"), .init(.grid, "A Y Return"), .init(.grid, "PageUp A Y Return"),
        // Continuous Grid
        .init(.grid, "B A Y H"), .init(.grid, "B V A X"), .init(.grid, "B A Y H A S D S H U"),
        .init(.grid, "B A Space S Return"), .init(.grid, "B A Y H Tab Tab A S D Tab"),
        .init(.grid, "B A Y H PageDown A Delete S Y H"), .init(.grid, "B A Y H B A S D"),
        .init(.grid, "B A Y H U A Y H U A S D U"),
        // Free Mode
        .init(.grid, "M Space"), .init(.grid, "M Return"), .init(.grid, "A M G S Y H"), .init(.freeMode, "R"),
        .init(.freeMode, "D K Return"), .init(.grid, "A Y M Space"), .init(.grid, "A M Comma"),
        .init(.grid, "A Y M U G S U"),
        // The drag key
        .init(.grid, "U A Y H U A S D U"), .init(.grid, "U A Y H U A S D E A A U"), .init(.grid, "U A Y H U S U"),
        .init(.grid, "U A Y H U A S D S Delete U"), .init(.grid, "U A S Delete S H U K A A U"),
        .init(.grid, "U A Y H U A S D M U"), .init(.grid, "U A Y H U M G A S D U"), .init(.grid, "U A Y H U U"),
        .init(.grid, "A Y U A S D U"), .init(.grid, "U A U S U"), .init(.grid, "A U S D F", .steadyHold),
        .init(.freeMode, "U G A S D U"), .init(.freeMode, "U U"), .init(.grid, "U A Y H U A S D", .steadyHold),
        .init(.grid, "U A Y H U A S D K A A", .steadyHold),
        // Quick Mode
        .init(.quickMode, "S Space"), .init(.quickMode, "Y A Delete S Z"), .init(.quickMode, "PageDown V S Return"),
        .init(.quickMode, "S Tab Space"), .init(.quickMode, "B A Space"),
        .init(.quickMode, "B A Space D Space F Space"), .init(.quickMode, "B A Space D Delete S Space"),
        .init(.quickMode, "B A Space B D Space"),
        // The grid of the front window
        .init(.windowGrid, "A A A"), .init(.windowGrid, "PageDown A S Delete D F"), .init(.windowGrid, "A S N"),
        .init(.windowGrid, "A M Return"), .init(.windowGrid, "A M G S Y H"), .init(.windowGrid, "U A A A U S S S U"),
        .init(.windowGrid, "A S U D U"),
    ]

    static let typingsWithHands = typings.flatMap { typing in Hands.allCases.map { (typing, $0) } }
        + clicksInFreeMode.map { ($0, .oneKeyAtATime) }

    @Test("Keys that overlap mean the same as separate ones", arguments: typings, Hands.allCases)
    func overlappingKeys(typing: Typing, hands: Hands) throws {
        let slow = try result(of: typing)
        #expect(slow.didSomething)
        #expect(try result(of: typing, hands) == slow)
    }

    @Test("Keys count although the overlay does not show the ones before yet", arguments: typingsWithHands)
    func lateOverlay(typing: Typing, hands: Hands) throws {
        #expect(try result(of: typing, hands, overlayIsLate: true) == result(of: typing))
    }

    @Test("Keys count although Quick Mode still checks the control of the click before",
          arguments: typings.filter { $0.start == .quickMode }, Hands.allCases)
    func lateApp(typing: Typing, hands: Hands) throws {
        #expect(try result(of: typing, hands, appIsLate: true) == result(of: typing))
    }

    @Test("Keys count although the front window is not found yet",
          arguments: typings.filter { $0.start == .windowGrid }, Hands.allCases)
    func lateWindow(typing: Typing, hands: Hands) throws {
        #expect(try result(of: typing, hands, windowIsLate: true) == result(of: typing))
    }

    /// The keys that are left all come at once, while an event is on its way. The test does that with each event.
    @Test("Keys count although macOS does not have the events of the ones before yet", arguments: typingsWithHands)
    func eventsOnTheirWay(typing: Typing, hands: Hands) throws {
        let slow = try result(of: typing)
        for number in slow.events.indices {
            for moment in FakePointer.Moment.allCases {
                let fast = try result(of: typing, hands, restDuring: (moment, number))
                #expect(fast == slow, "event \(number), \(moment)")
            }
        }
    }

    // MARK: Helpers

    /// What the person has in the end.
    private struct Result: Equatable {
        let events: [FakePointer.Event]
        let phase: RuntimePhase
        let status: RuntimeStatus?
        let content: OverlayFrame.Content?
        let words: String?

        /// Without that, a comparison would prove nothing.
        var didSomething: Bool { !events.isEmpty }
    }

    private func result(
        of typing: Typing, _ hands: Hands = .oneKeyAtATime, windowIsLate: Bool = false,
        overlayIsLate: Bool = false, appIsLate: Bool = false,
        restDuring moment: (moment: FakePointer.Moment, event: Int)? = nil
    ) throws -> Result {
        let stage = RuntimeStage(typing.settings), left = Locked(typing.events(hands))
        var answers = 0
        /// The app in front says that the chosen controls are still there.
        func confirmControls() throws {
            while stage.controls.checks.count > answers {
                answers += 1
                try stage.confirmControl()
            }
        }
        /// Types the next key. Nobody waits for what follows from it.
        @Sendable func typeNext() -> Bool {
            guard let next = left.update({ $0.isEmpty ? nil : $0.removeFirst() }) else { return false }
            return stage.meanwhile(next) == .consume
        }
        switch typing.start {
        case .grid: stage.openGrid()
        case .windowGrid:
            stage.openGrid()
            stage.openGrid()
            if windowIsLate { while typeNext() {} }
            try stage.windows.latest().find()
            stage.settle()
        case .freeMode: stage.openFreeMode()
        case .quickMode:
            // The labels A, D and F belong to checkboxes, and S to an item of a list.
            try stage.openQuickMode(.init(
                count: 17, roles: [.checkBox, .selectableItem, .checkBox, .checkBox],
                names: ["Bold", "Inbox", "Italic", "Underline", "Export"]))
        }
        if let moment {
            stage.pointer.once(moment.moment, ofEvent: moment.event) { while typeNext() {} }
        }
        if overlayIsLate { stage.holdFrames() }
        while typeNext() {
            stage.settle()
            if !appIsLate { try confirmControls() }
        }
        if overlayIsLate { stage.showFrames() }
        try confirmControls()
        #expect(left.value.isEmpty, "a key has gone to the front app")
        return Result(
            events: stage.pointer.events, phase: stage.phase, status: stage.status, content: stage.frame?.content,
            words: stage.frame?.statusText)
    }
}
