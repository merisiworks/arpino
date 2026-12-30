import Foundation
@testable import ArpinoCore

extension DisplaySnapshot {
    /// One display of 1440 by 900 points.
    static let oneDisplay = DisplaySnapshot(
        generation: 11,
        displays: [DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_440, height: 900))])

    /// The same display, and a second one of the same size to the right of it.
    static let twoDisplays = DisplaySnapshot(
        generation: 11,
        displays: oneDisplay.displays
            + [DisplayDescriptor(id: 2, frame: DesktopRect(x: 1_440, y: 0, width: 1_440, height: 900))])

    /// The person has unplugged every display.
    static let noDisplay = DisplaySnapshot(generation: 12, displays: [])
}

extension RuntimeEnvironment {
    /// One display, the settings for tests and the permission. Clicks are off.
    static let ready = RuntimeEnvironment(
        configurationGeneration: 7, displaySnapshot: .oneDisplay,
        capability: Capability(generation: 17, hasPermission: true))
}

extension SafetyKernel {
    /// A kernel that cannot post anything.
    static func withoutOutput(now: @escaping @Sendable () -> UInt64 = { 100 }) -> SafetyKernel {
        SafetyKernel(monotonicNowNanoseconds: now, hasPermission: { true })
    }
}

/// A runtime that has started and is ready, on a kernel of the test, and what it reported to the app.
final class ReadyRuntime: Sendable {
    let runtime: AppRuntime
    let presenter = RecordingOverlayPresenter()
    let statuses = Locked<[RuntimeStatus]>([])

    init(kernel: any SafetyKernelControlling) {
        runtime = AppRuntime(
            safetyKernel: kernel, overlayPresenter: presenter, statusHandler: { [statuses] in statuses.append($0) })
        runtime.start(environment: .ready)
    }

    var phase: RuntimePhase { runtime.snapshot.phase }

    /// The person resumes, and the app reports the environment again.
    func resume() { resume(with: runtime.issueExplicitRecoveryToken()) }

    func resume(with token: RuntimeExplicitRecoveryToken?) {
        runtime.replaceEnvironment(.ready, explicitRecoveryToken: token)
    }
}
