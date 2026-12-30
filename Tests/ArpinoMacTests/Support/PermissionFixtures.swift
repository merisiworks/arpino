import Foundation
@testable import ArpinoCore
@testable import ArpinoMac

/// Takes the place of macOS, which keeps the permission, and of the prompt that it can show.
final class FakePermission: Sendable {
    enum Call: Sendable { case read, readPrompt, ask, recordPrompt }

    let answer: Locked<MacPermission>
    /// macOS will probably not show its prompt.
    let promptIsUsedUp = Locked(false)
    /// What macOS was asked, in order.
    let calls = Locked<[Call]>([])
    /// Runs inside a read, after its answer is fixed.
    let duringRead = Hook()

    init(_ answer: MacPermission = .granted) { self.answer = Locked(answer) }

    func permissionCenter() -> MacPermissionCenter {
        MacPermissionCenter(
            read: { [self] in
                calls.append(.read)
                let answer = answer.value
                duringRead.pass()
                return answer
            },
            ask: { [self] in calls.append(.ask) },
            promptIsUsedUp: { [self] in calls.append(.readPrompt); return promptIsUsedUp.value },
            recordRequest: { [self] in calls.append(.recordPrompt) })
    }
}
