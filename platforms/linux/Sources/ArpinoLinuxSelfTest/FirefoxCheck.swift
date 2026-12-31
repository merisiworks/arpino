import ArpinoCore
import ArpinoLinuxLogic
import Foundation

func checkFirefox(_ catalog: QuickModeCatalogRequest, _ targets: LinuxCoreTargets, _ window: any RuntimeWindow) throws {
    let controls = catalog.candidates
    let page = controls.filter { (168...192).contains($0.frame.width) && (56...64).contains($0.frame.height) }
    try require(page.filter { $0.role == .button }.count == 1, "did not see one enabled button")
    let links = page.filter { $0.role == .link }
    try require(links.count == 2 && links.allSatisfy { catalog.names[$0.token] == nil },
                "expected two links with labels only")
    for (index, item) in page.enumerated() {
        let point = item.point
        let check = targets.checks(for: item)
        try require(window.isOnTop(at: point) && check.look(.beforeTheMove, point) == .isThere &&
                    check.look(.beforeThePress, point) == .isThere && check.isCurrent(), "Quick Mode check failed")
        let attempt = UInt64(index + 1)
        let cell = DesktopRect(x: point.x - 14, y: point.y - 8, width: 28, height: 16)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var response: GuidedTargetQueryOutcome?
        targets.propose(.init(attempt: attempt, kind: .wholeCell, anchor: point, area: cell)) {
            response = $0
            ready.signal()
        }
        defer { targets.cancel(attempt: attempt) }
        guard ready.wait(timeout: .now() + 1) == .success, case .found(let proposals, true) = response,
              proposals.count == 1, let proposal = proposals.first, proposal.target == point,
              proposal.controlFrame == item.frame else { throw Failed("Firefox suggestion missing") }
        let guided = targets.checks(for: proposal)
        try require(guided.look(.beforeTheMove, point) == .isThere &&
                    guided.look(.beforeThePress, point) == .isThere, "Firefox confirmation failed")
    }
    report("Firefox controls", "passed", "found the button and both links, skipped the disabled button")
}
