import Foundation

/// The search for a control near the chosen spot, and what came of it. While there is one, the key that chose the spot
/// does not click. The person first sees what is there and then clicks with another key.
struct RuntimeGuidance {
    enum Phase: Equatable {
        /// The key that chose the spot is still down. Its release begins the search.
        case awaitingRelease
        case searching
        case proposed(GuidedTargetProposal)
        /// The pointer goes to the control now. Right before that, the kernel asks the app whether it is still there.
        case acting(GuidedTargetProposal, Purpose)
        /// There is no control to propose.
        case settled(OverlayGuidanceState)
    }

    enum Purpose: Equatable {
        /// It is the only control in the chosen cell, so the pointer goes there by itself. Any key takes that back.
        case move(GuidedMoveRelease)
        /// The person has clicked it with a key that does this.
        case click(PointerAction, Set<KeyModifier>)
        /// The person has pressed the key of Free Mode, and that mode opens there.
        case freeMode
    }

    let query: GuidedTargetQuery
    var phase: Phase
    /// The grid key that chose the spot. Nil if it was up already when the search began.
    var key: String?
    /// Only if there are several. Tab goes from one to the next.
    var choices: [GuidedTargetProposal]?
    /// The place of the control in that list. Before the controls are known, how far Tab has gone.
    var choice = 0
    /// Tab came before the controls were known.
    var choiceIsEarly = false
    /// The overlay has shown what is offered. Before that, no key clicks it.
    var isSeen = false
    /// The confirm key or a click key went down while the control was marked. Its release clicks the control.
    var press: ClickKeyPress?
    /// Tab has asked for a control in vain. Until then, what acts on a control still means that one.
    var missingControlEnd: UInt64?

    var attempt: UInt64 { query.attempt }

    /// The control that a click key clicks now.
    var marked: GuidedTargetProposal? {
        if isSeen, case .proposed(let control) = phase { control } else { nil }
    }

    /// Tab has asked for a control that the overlay does not show yet. The keys that act on a control wait for it, so
    /// that they do not take the exact spot instead.
    var isAwaited: Bool {
        switch phase {
        case .awaitingRelease, .searching: choiceIsEarly
        case .proposed: choiceIsEarly && !isSeen
        case .acting, .settled: false
        }
    }

    /// The person has decided what happens at the control, and that comes next.
    var isDecided: Bool {
        switch phase {
        case .acting(_, .click), .acting(_, .freeMode): true
        case .acting(_, .move), .awaitingRelease, .searching, .proposed, .settled: false
        }
    }

    /// What the clicked control gets, once its key is up.
    var acceptedAction: PointerAction? {
        if case .acting(_, .click(let action, _)) = phase { action } else { nil }
    }

    /// Something else is offered now.
    mutating func offer(_ phase: Phase) {
        self.phase = phase
        isSeen = false
    }
}

/// A chosen cell that is searched for controls while its small grid is already on screen. A key that asks for something
/// else ends the search.
struct RuntimeGuidedCell {
    let query: GuidedTargetQuery
    /// The key that chose the cell. The search begins with its release, or with Tab. Nil if Tab searches it again.
    var key: String?
    var isSearched = false
    /// Set with that release, if no other key was down. Then the pointer goes to the only control by itself.
    var automaticMove: GuidedMoveRelease?
    /// How far Tab has gone already. That counts once the controls are known. Nil without Tab.
    var choice: Int?
}

extension [GuidedTargetProposal] {
    /// The place of a choice in the list. After the last control comes the first one again.
    func place(of choice: Int) -> Int { (choice % count + count) % count }
}
