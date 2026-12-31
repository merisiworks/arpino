import ArpinoLinuxLogic
import ArpinoLinuxNative
import Foundation
import MerisiCore

/// The Shortcuts pane after an edit. The three mode selectors and the
/// pause chord are visible. Redo is disabled and must never get a label.
func checkQtControls(provider: LinuxWindowProvider, geometry: ResolvedOverlayGeometry) throws {
    let quick = makeLinuxQuickModeProvider(windows: provider)
    defer { quick.cancel(sessionGeneration: 1) }
    let ready = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: RuntimeQuickModeDiscovery?
    quick.discover(sessionGeneration: 1, scope: geometry.display.frame) { result = $0; ready.signal() }
    guard ready.wait(timeout: .now() + 2) == .success, case .complete(let catalog) = result,
          case .success(let typing) = QuickModeTypingState.begin(catalog.request)
    else { throw Failed("Qt control scan failed") }
    let roles = typing.catalog.hints.map { $0.candidate.role }
    try require(roles.filter { $0 == .selectableItem }.count == 7 &&
                roles.filter { $0 == .popUpButton }.count == 4 &&
                roles.filter { $0 == .checkBox }.count == 5,
                "unexpected Qt labels: \(roles)")
    let names = typing.catalog.hints.compactMap(\.searchName)
    try require(names.contains("undo") && names.contains("close") && !names.contains("redo") &&
                !names.contains("openarpinoatlogin"), "unexpected searchable controls: \(names)")
    for hint in typing.catalog.hints {
        nonisolated(unsafe) var confirmation: RuntimeQuickModeConfirmation?
        quick.confirm(catalogIdentity: catalog.identity, hint: hint) { confirmation = $0; ready.signal() }
        guard ready.wait(timeout: .now() + 1) == .success, case .confirmed(let proof) = confirmation,
              proof.point == hint.advisoryActionPoint, proof.submissionProbe(), proof.submissionCheck()
        else { throw Failed("Qt control could not be verified") }
        quick.retireConfirmation(sessionGeneration: 1)
        try require(!proof.submissionCheck(), "retired Qt proof accepted")
    }
}

/// For the private GTK window in window-check.py. Runs actual KWin, AT-SPI,
/// Core label layout and confirmation, without ever creating a mouse.
final class QuickCheck {
    let annotation: OverlayQuickModeAnnotation
    private let quick: LinuxQuickModeProvider
    private let identity: UUID
    private let hint: QuickModeHint
    private let item: QuickModeHint
    private let range: Bool
    private let maximize: QuickModeHint?
    private let guidance: LinuxGuidedTargetProvider
    private let proposal: GuidedTargetProposal
    var point: DesktopPoint { hint.advisoryActionPoint }

    init(provider: LinuxWindowProvider, geometry: ResolvedOverlayGeometry, fontSize: Double) throws {
        quick = makeLinuxQuickModeProvider(windows: provider)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: RuntimeQuickModeDiscovery?
        quick.discover(sessionGeneration: 1, scope: geometry.display.frame) { result = $0; ready.signal() }
        guard ready.wait(timeout: .now() + 2) == .success, case .complete(let catalog) = result
        else { throw Failed("control scan failed") }
        let frame = geometry.targetFrame, status = "Quick Mode · Type a label · Space to click · Esc to close"
        guard catalog.request.scope == frame, case .success(let typing) = QuickModeTypingState.begin(catalog.request),
              let first = typing.catalog.hints.first,
              let layout = QuickModeOverlayLayout.plan(
                for: typing.catalog, in: frame, display: geometry.display.frame,
                statusTexts: [status], adjacentStatusTexts: [status], fontSize: fontSize)
        else { throw Failed("could not place Quick Mode labels") }
        let roles = typing.catalog.hints.map { $0.candidate.role }
        range = roles.count == 8
        guard let last = typing.catalog.hints.last else { throw Failed("empty label list") }
        let header = roles == [.button, .button, .button]
        if header {
            let buttons = typing.catalog.hints
            try require(buttons.compactMap(\.searchName) == ["minimize", "maximize", "close"] &&
                        buttons.allSatisfy { (0...60).contains($0.advisoryActionPoint.y - frame.y) } &&
                        first.advisoryActionPoint.x < buttons[1].advisoryActionPoint.x &&
                        buttons[1].advisoryActionPoint.x < last.advisoryActionPoint.x,
                        "the labels did not reach the three GTK title buttons")
            maximize = buttons[1]
        } else {
            let suffix: [TargetControlRole] = range ? [.selectableItem, .selectableItem] : []
            try require(roles == [.button, .button, .textField, .checkBox, .checkBox, .selectableItem] + suffix,
                        "unexpected labels: \(roles)")
            try require(last.searchName == nil, "list item name")
            maximize = nil
        }
        item = last
        annotation = OverlayQuickModeAnnotation(statusText: status, hints: layout.labels,
                                                statusShelf: layout.adjacentStatus)
        identity = catalog.identity
        hint = first
        guidance = makeLinuxGuidedTargetProvider(windows: provider)
        let anchor = first.advisoryActionPoint
        // This smaller cell crosses the real button, entirely in the client.
        let width = header ? 16.0 : 48.0
        let cell = DesktopRect(x: anchor.x - width / 2, y: anchor.y - 8, width: width, height: 16)
        let query = GuidedTargetQuery(attempt: 1, kind: .singleTargetCell, anchor: anchor,
                                      displayFrame: frame, selectedCell: cell)
        nonisolated(unsafe) var outcome: GuidedTargetQueryOutcome?
        guidance.propose(query) { outcome = $0; ready.signal() }
        guard ready.wait(timeout: .now() + 1) == .success,
              case .proposed(let choice) = outcome, choice.target == anchor, choice.controlFrame == cell
        else { throw Failed("Guided did not clip the button to the selected cell") }
        proposal = choice
        try require(header || (abs(point.x - frame.x - frame.width / 2) < 2 && (5...80).contains(point.y - frame.y)),
                    "the first label did not reach the top button")
    }

    func cancel() {
        guidance.cancel(attempt: proposal.attempt)
        quick.cancel(sessionGeneration: 1)
    }

    private func guidedConfirmation() throws -> GuidedTargetConfirmationOutcome {
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: GuidedTargetConfirmationOutcome?
        guidance.confirm(proposal) { result = $0; ready.signal() }
        guard ready.wait(timeout: .now() + 1) == .success, let result else { throw Failed("Guided confirmation hung") }
        return result
    }

    private func confirmation(_ target: QuickModeHint) throws -> RuntimeQuickModeConfirmation {
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: RuntimeQuickModeConfirmation?
        quick.confirm(catalogIdentity: identity, hint: target) { result = $0; ready.signal() }
        guard ready.wait(timeout: .now() + 1) == .success, let result else { throw Failed("confirmation hung") }
        return result
    }

    func checkChange(click: (RuntimeQuickModeConfirmedTarget, Bool, Bool) throws -> Void) throws {
        if let maximize {
            guard case .confirmed(let proof) = try confirmation(maximize),
                  proof.point == maximize.advisoryActionPoint, proof.submissionProbe(), proof.submissionCheck()
            else { throw Failed("the middle title button could not be verified") }
            quick.retireConfirmation(sessionGeneration: 1)
        }
        guard case .confirmed(let row) = try confirmation(item),
              row.point == item.advisoryActionPoint, row.submissionProbe(), row.submissionCheck()
        else { throw Failed("the last label could not be verified") }
        quick.retireConfirmation(sessionGeneration: 1)
        guard case .confirmed(let proof) = try confirmation(hint), !row.submissionCheck(),
              proof.point == point, proof.submissionProbe(), proof.submissionCheck()
        else { throw Failed("the unchanged control was refused") }
        guard case .confirmed(let selected) = try guidedConfirmation(), selected.target == point,
              selected.submissionProbe?() == true, selected.submissionCheck()
        else { throw Failed("Guided refused the unchanged button") }
        if let maximize {
            report("GTK title bar", "shown", "Minimize, Maximize and Close verified without pressing them")
            guard readLine() == "header", case .changed = try confirmation(hint), !proof.submissionCheck(),
                  case .changed = try confirmation(maximize), case .changed = try confirmation(item),
                  case .changed = try guidedConfirmation(), !selected.submissionCheck()
            else { throw Failed("a rearranged title button was still accepted") }
            return
        }
        report("Quick Mode", "shown", range ? "eight labels, including three list items" :
               "six labels, one verified list item and a button verified by Quick and Guided")
        guard let mutation = readLine() else { throw Failed("no mutation sent") }
        if range {
            try require(mutation == "range" || mutation == "range-disable", "expected a list selection")
            quick.retireConfirmation(sessionGeneration: 1)
            guard case .confirmed(let fresh) = try confirmation(item), fresh.point == item.advisoryActionPoint
            else { throw Failed("the list changed before the click") }
            try click(fresh, mutation == "range-disable", true)
            return
        }
        if mutation == "rename" {
            try require(hint.searchName == "first", "missing button name in an eligible window")
        } else {
            try require(hint.searchName == nil, "password window allowed name search")
        }
        if mutation == "click" || mutation == "click-disable" {
            quick.retireConfirmation(sessionGeneration: 1)
            guard case .confirmed(let fresh) = try confirmation(hint), fresh.point == point
            else { throw Failed("the button changed before the click") }
            try click(fresh, mutation == "click-disable", false)
            return
        }
        guard case .changed = try confirmation(hint), !proof.submissionCheck()
        else { throw Failed("a stale control was still confirmed") }
        if mutation == "disable" {
            guard case .changed = try confirmation(item) else { throw Failed("disabled row accepted") }
        }
        if mutation == "rename" { return }
        guard case .changed = try guidedConfirmation(), !selected.submissionCheck()
        else { throw Failed("Guided still accepted the changed button") }
    }
}
