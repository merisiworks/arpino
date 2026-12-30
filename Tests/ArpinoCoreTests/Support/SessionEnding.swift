import Testing
@testable import ArpinoCore

/// Everything that can end a session of Free Mode while one of its moves or scrolls is on its way.
enum SessionEnding: CaseIterable, Sendable {
    // The person.
    case escape, otherMode, sameModeAgain, keyRecording, quit
    // The app.
    case notListening, newSettings, silentRuntime
    // macOS, or a failure.
    case noPermission, brokenKeyStream, failOpen

    /// The next session is open afterwards.
    var opensAMode: Bool { self == .otherMode || self == .sameModeAgain }

    func happen(on stage: KernelStage) {
        let kernel = stage.kernel
        switch self {
        case .escape: kernel.press("Escape")
        case .otherMode: _ = kernel.openSession(.grid, .display, .testing)
        case .sameModeAgain: _ = kernel.openSession(.free, .display, .testing)
        case .keyRecording: kernel.setPassesEveryKey(true)
        case .quit: kernel.prepareForShutdown { _ in }
        case .notListening: kernel.setKeyMap(nil)
        case .newSettings: kernel.setKeyMap(.testing(generation: 8))
        case .silentRuntime: stage.letPass(.seconds(1))
        case .noPermission: stage.hasPermission.value = false
        case .brokenKeyStream: kernel.inputStreamDisconnected()
        case .failOpen: kernel.forceFailOpen()
        }
    }
}
