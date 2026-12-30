import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// What follows from the order of the questions and of the names. No page is needed for that.
struct ChromiumAnswersTests {
    /// The control is an entry of a menu that lies over a page. A checkbox of the page lies below both and reaches out
    /// of the menu. The dialog opens only after the labels have come. The player is around the control and stands for
    /// it. And the page lies in another one, with a menu of its own.
    enum Part: Int, CaseIterable {
        case control = 1, menu, page, checkbox, dialog, player, outerPage, outerMenu

        var element: AXUIElement { FakeTargetApp.token(rawValue) }
        var frame: DesktopRect {
            switch self {
            case .control: DesktopRect(x: 300, y: 300, width: 200, height: 20)
            case .menu: DesktopRect(x: 280, y: 200, width: 240, height: 300)
            case .page: DesktopRect(x: 100, y: 100, width: 1_600, height: 1_000)
            case .checkbox: DesktopRect(x: 390, y: 305, width: 200, height: 10)
            case .dialog: DesktopRect(x: 350, y: 250, width: 400, height: 200)
            case .player: DesktopRect(x: 250, y: 250, width: 300, height: 100)
            case .outerPage: DesktopRect(x: 0, y: 0, width: 1_920, height: 1_080)
            case .outerMenu: DesktopRect(x: 250, y: 280, width: 300, height: 100)
            }
        }
        var role: String { [.page, .outerPage].contains(self) ? "AXWebArea" : kAXGroupRole }
        var isInThePage: Bool { ![.outerPage, .outerMenu].contains(self) }
        var isReached: Bool { [.control, .player].contains(self) }
    }

    private static let inTheMenu = DesktopPoint(x: 290, y: 310), inThePage = DesktopPoint(x: 120, y: 310)
    private static let onTheCheckbox = DesktopPoint(x: 550, y: 310)
    /// The edges of the control. The checkbox lies below the right one.
    private static let left = DesktopPoint(x: 302, y: 310), right = DesktopPoint(x: 498, y: 310)

    private enum Step {
        /// A question at the point, at a place beside the control, or at another place in it.
        case ask, askAt(DesktopPoint), askInTheControl(DesktopPoint)
        case name(Part)
        case newRound
    }

    /// The first step is at 1, the next one at 2.
    private func answers(after steps: [Step]) -> ChromiumAnswers {
        func place(_ part: Part) -> AppQuestions.Place {
            (part.element, ElementFacts(role: part.role, frame: part.frame))
        }
        let around: [Part] = [.control, .player, .menu, .page, .outerPage]
        var answers = ChromiumAnswers(
            about: place(.control), in: Set(around.map(\.element)), page: Part.page.element,
            atThePoint: Set((around + [.checkbox, .outerMenu]).map(\.element)))
        for (step, time) in zip(steps, UInt64(1)...) {
            switch step {
            case .ask: answers.ask(at: .point, time)
            case .askAt(let point): answers.ask(at: .beside(point), time)
            case .askInTheControl(let point): answers.ask(at: .own(point), time)
            case .newRound: answers.beginRound()
            case .name(let part):
                answers.add(ChromiumAnswers.Name(
                    place: place(part), time: time, element: part.element, isInThePage: part.isInThePage,
                    isReached: part.isReached))
            }
        }
        return answers
    }

    // MARK: The order of the answers

    @Test("What Chromium names at first tells nothing, because it can be an old answer", arguments: Part.allCases)
    func firstName(part: Part) {
        let answers = answers(after: [.ask, .name(part)])
        #expect(answers.mark == nil && answers.isOpen && !answers.canBeCovered)
    }

    @Test("Once the answer about a place beside the control has come, the next one is about the control")
    func order() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .ask, .name(.menu)]
        let mark = answers(after: steps)
        #expect(mark.mark?.time == 3 && mark.delay == 3 && mark.isOpen)
        let control = answers(after: steps + [.name(.control)])
        #expect(control.mark == nil && control.start == 4 && !control.isOpen && !control.isCovered)
    }

    /// The questions of the search before can still be open then.
    @Test("A name that comes before the question at the place beside the control does not come from there")
    func earlyName() {
        let answers = answers(after: [
            .ask, .name(.control), .name(.menu), .askAt(Self.inTheMenu), .ask, .name(.control),
        ])
        #expect(answers.mark == nil && answers.isOpen)
    }

    @Test("Before the first answer about another place, it is only too early to tell anything")
    func nothingFromElsewhere() {
        #expect(answers(after: [.ask, .name(.page), .askAt(Self.inTheMenu), .ask, .name(.control)]).isOpen)
    }

    @Test("In a new round, only new names count")
    func newRound() {
        let steps: [Step] = [
            .ask, .name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu), .name(.control), .newRound,
        ]
        let before = answers(after: steps)
        #expect(before.isOpen && before.start == nil)
        #expect(answers(after: steps + [.askAt(Self.inThePage), .ask, .name(.page), .name(.control)]).start == 9)
        let mark = answers(after: steps.dropLast(2) + [.askAt(Self.inTheMenu), .ask, .newRound])
        #expect(mark.mark == nil)
    }

    @Test("The longest time that the page has needed is its delay")
    func delay() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .ask, .name(.menu)]
        #expect(answers(after: steps).delay == 3)
        #expect(answers(after: steps + [.newRound, .askAt(Self.inThePage), .ask, .name(.page)]).delay == 3)
    }

    /// If no other place helps, nothing shows how long the page needs.
    @Test("After the longest time that a page may need, the last question before that has its answer")
    func lastAnswered() {
        let answers = answers(after: [
            .ask, .name(.control), .ask, .askAt(Self.inTheMenu), .askInTheControl(Self.left), .ask,
        ])
        #expect((10...16).map { answers.lastAnswered(after: 10, at: $0) } == [nil, 1, 1, 3, 3, 3, 6])
    }

    // MARK: Several explanations

    /// The page finds a control also in its label, and in an invisible part that makes a link larger.
    @Test("The name of the control can come from each place that has told nothing yet")
    func twoPlaces() {
        let steps: [Step] = [
            .ask, .name(.control), .askAt(Self.inTheMenu), .ask, .askAt(Self.inThePage), .ask,
            .name(.menu), .name(.control), .name(.page),
        ]
        let control = answers(after: steps.dropLast())
        #expect(control.isUnclear && !control.canBeCovered && control.mark == nil && control.start == nil)
        let page = answers(after: steps)
        #expect(page.mark?.time == 5 && page.isOpen)
        #expect(answers(after: steps + [.name(.control)]).start == 6)
    }

    @Test("If nobody has asked at the control since then, a name from another place is no mark")
    func noQuestionSinceThen() {
        #expect(answers(after: [.ask, .name(.control), .askAt(Self.inTheMenu), .name(.menu)]).mark == nil)
    }

    @Test("As long as another place can still tell the control, the name of something else is no mark")
    func openPlace() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .askAt(Self.inThePage), .ask]
        #expect(answers(after: steps + [.name(.page)]).mark == nil)
        #expect(answers(after: steps + [.name(.menu), .name(.page)]).mark?.time == 5)
    }

    @Test("At a place beside the control, the page always finds the same")
    func samePlaceAgain() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu)]
        #expect(answers(after: steps + [.askAt(Self.inTheMenu), .ask, .name(.control)]).start == 4)
        // So this one lies over the point.
        let page = steps + [.name(.control), .askAt(Self.inTheMenu), .ask, .name(.page)]
        #expect(answers(after: page).isCovered && answers(after: page).mark == nil)
    }

    /// For example a bar at the top of GitHub or DuckDuckGo. The page finds it also at places outside of its frame.
    @Test("What is around the control can be larger than its frame")
    func largerThingAround() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inThePage), .ask, .name(.menu)]
        #expect(answers(after: steps).mark?.time == 3)
        #expect(answers(after: steps + [.name(.control)]).start == 4)
    }

    /// For example the player of a video. Chromium draws it itself, so it has no invisible parts.
    @Test("Something that stands for the control is not larger than its frame")
    func player() {
        func answers(_ first: DesktopPoint, _ second: DesktopPoint, _ part: Part) -> ChromiumAnswers {
            self.answers(after: [
                .ask, .name(.control), .askAt(first), .ask, .askAt(second), .ask, .name(part), .name(.player),
            ])
        }
        #expect(answers(Self.inTheMenu, Self.inThePage, .menu).start == 4)
        #expect(answers(Self.inThePage, Self.inTheMenu, .page).isUnclear)
    }

    /// The page has looked at the edge of the control before its answer about the first place came.
    @Test("As long as the last name can come from another place, it tells nothing about the control",
          arguments: [(inTheMenu, .menu), (onTheCheckbox, .checkbox)] as [(DesktopPoint, Part)])
    func answersInAnotherOrder(place: DesktopPoint, part: Part) {
        let answers = answers(after: [
            .ask, .name(.page), .askAt(place), .askInTheControl(Self.right), .ask, .name(.control), .name(part),
        ])
        #expect(answers.mark?.time == 3 && answers.isOpen)
    }

    // MARK: Something over the control

    /// For example a link in a bar under a dialog. At the top of GitHub, such links take all clicks up to the edge of
    /// the page.
    @Test("Something below the control can be larger than its frame. So it is not clear where the page has found it")
    func largerThingBelow() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inThePage), .ask, .name(.checkbox)]
        let checkbox = answers(after: steps)
        #expect(checkbox.mark == nil && checkbox.isOpen && checkbox.canBeCovered)
        // It can also lie over the point, and what the page has found at the other place is the control.
        let control = answers(after: steps + [.name(.control)])
        #expect(control.isUnclear && control.canBeCovered)
        let next = steps + [.name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu)]
        #expect(answers(after: next + [.name(.control)]).start == 8)
        #expect(answers(after: next + [.name(.checkbox)]).isCovered)
    }

    @Test("If it lies at the other place too, it hides the control there")
    func thingBelowAtTheOtherPlace() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.onTheCheckbox), .ask, .name(.checkbox)]
        let checkbox = answers(after: steps)
        #expect(checkbox.mark?.time == 3 && checkbox.isOpen && checkbox.canBeCovered)
        #expect(answers(after: steps + [.name(.control)]).start == 4)
    }

    @Test("What comes up over the point stays there")
    func entryFromBelow() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu), .name(.checkbox)]
        #expect(answers(after: steps).isCovered)
        // If Chromium names the control after all, these names were old answers. So each question can still be open.
        let control = steps + [.ask, .name(.control)]
        #expect(answers(after: control).isOpen)
        let round: [Step] = [.askAt(Self.inThePage), .ask, .name(.page), .name(.control)]
        #expect(answers(after: control + round).isUnclear)
        #expect(answers(after: control + round + round).start == 10)
        // Nothing else can take its place there. So these names were old answers too.
        let menu = answers(after: [
            .ask, .name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu), .name(.control), .ask, .name(.page),
            .ask, .name(.menu),
        ])
        #expect(menu.mark?.time == 3 && menu.isOpen)
    }

    /// For example the shadow behind a dialog, if the page does not describe it.
    @Test("Something around the control that the page names at the point is a layer over it")
    func layer() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inThePage), .ask, .name(.page), .name(.menu)]
        let answers = answers(after: steps)
        #expect(answers.isCovered && !answers.canBeCovered)
    }

    @Test("Something new covers the control at once, also if it lies at the other place too")
    func newDialog() {
        let answers = answers(after: [.ask, .name(.control), .askAt(Self.onTheCheckbox), .ask, .name(.dialog)])
        #expect(answers.isNew(answers.last) && answers.isCovered)
    }

    /// If it had nothing there, the page of the control would answer. That one can still have late answers.
    @Test("Whatever a page around the one of the control names is on top of it, and no later name changes that",
          arguments: [.outerPage, .outerMenu] as [Part])
    func outerPage(part: Part) {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu), .name(part)]
        #expect(answers(after: steps).isCovered)
        let control = answers(after: steps + [.name(.control)])
        #expect(control.isCovered && control.start == nil)
        let menu = answers(after: steps + [.askAt(Self.inTheMenu), .ask, .name(.menu)])
        #expect(menu.isCovered && menu.mark == nil)
        // It can lie at a second place too.
        let twoPlaces: [Step] = [.askAt(Self.inTheMenu), .ask, .askAt(Self.inThePage), .ask, .name(.menu), .name(part)]
        #expect(answers(after: [.ask, .name(.control)] + twoPlaces).mark == nil)
    }

    /// The page does not describe the layer, so nobody knows how large it is. But it lies in the menu.
    @Test("After a hit outside of the menu, the control can still be below a layer in the menu")
    func placeOutsideOfALayer() {
        let steps: [Step] = [
            .ask, .name(.control), .askAt(Self.inThePage), .ask, .name(.page), .name(.control), .ask, .name(.menu),
        ]
        func control(after place: Step) -> ChromiumAnswers { answers(after: steps + [place, .ask, .name(.control)]) }
        #expect(answers(after: steps).isCovered)
        #expect(control(after: .askInTheControl(Self.inThePage)).isCovered)
        // In the menu, a hit on the control shows that there is none. So the names before were old answers.
        #expect(control(after: .askInTheControl(Self.left)).isOpen)
        // The layer covers what makes the control larger too.
        #expect(control(after: .askAt(Self.inTheMenu)).isOpen)
    }

    // MARK: Other places in the control

    @Test("A hit at another place in the control shows it too")
    func placeInTheControl() {
        let steps: [Step] = [
            .ask, .name(.control), .askAt(Self.inTheMenu), .askInTheControl(Self.left), .ask, .name(.menu),
        ]
        #expect(answers(after: steps).mark?.time == 3)
        #expect(answers(after: steps + [.name(.control)]).start == 4)
    }

    @Test("Everything else that the page finds in the control covers it", arguments: Part.allCases)
    func thingInTheControl(part: Part) {
        let answers = answers(after: [
            .ask, .name(part == .control ? .page : .control), .askInTheControl(Self.right), .ask, .name(part),
        ])
        #expect(answers.mark == nil && answers.start == nil && !answers.canBeShown)
        #expect(answers.isCovered == ![.control, .player].contains(part))
    }

    /// The checkbox can lie over the point. The page finds the control beside it anyway.
    @Test("Of the places in the control, only those tell something that what can cover the point covers too")
    func placeBesideACover() {
        func control(after place: DesktopPoint) -> ChromiumAnswers {
            answers(after: [
                .ask, .name(.menu), .askAt(Self.onTheCheckbox), .askInTheControl(place), .ask, .name(.checkbox),
                .name(.control),
            ])
        }
        #expect(control(after: Self.left).isUnclear)
        #expect(control(after: Self.right).start == 4)
    }

    // MARK: A page that names itself

    /// It does that where it does not know what is there, for example at the space between a picture and a word.
    @Test("If a page names itself at the point, another place in the control tells more")
    func gap() {
        let steps: [Step] = [.ask, .name(.control), .askAt(Self.inTheMenu), .ask, .name(.menu), .name(.page)]
        let page = answers(after: steps)
        #expect(page.isPageNamed && page.isCovered && page.start == nil && page.startBesideTheGap == nil)
        // Only the answer after that shows that nothing else has come up at the point.
        let edge = steps + [.askInTheControl(Self.left), .ask, .name(.control)]
        #expect(answers(after: edge).start == nil && answers(after: edge).startBesideTheGap == nil)
        let again = answers(after: edge + [.name(.page)])
        #expect(again.start == nil && again.startBesideTheGap == 7)
    }

    /// Then something that the page does not describe has come up since then.
    @Test("The control can also have been on top at the point before that. Then its age counts from there")
    func oldAnswerBeforeTheGap() {
        let answers = answers(after: [
            .ask, .name(.control), .askAt(Self.inThePage), .ask, .name(.page), .askInTheControl(Self.left), .ask,
            .name(.control), .name(.page),
        ])
        #expect(answers.startBesideTheGap == 4)
    }
}

private extension ChromiumAnswers {
    /// The control is named now, but that can also come from another place.
    var isUnclear: Bool { canBeShown && start == nil }
}
