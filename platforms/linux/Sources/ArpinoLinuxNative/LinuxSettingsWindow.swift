import ArpinoLinuxLogic
import Foundation
import MerisiCore

/// The tray owns the child's lifetime. Only editing needs the Core lease,
/// which closes any preview and prevents shortcut activation. The passive
/// access check must also work when listening could not start.
public final class LinuxSettingsWindow: @unchecked Sendable {
    public enum State { case closed, opening, open, unavailable, failed }
    public enum Content { case editor(LinuxInputHolder), permissions }
    private let content: Content
    private let ui: LinuxUIThread
    private let changed: (State) -> Void
    private var opening: UUID?
    private var child: Process?
    private var keyLabels: LinuxWindowFeed?
    private var editing: LinuxCoreInput?
    private var held: (AppRuntime, RuntimeInteractiveSettingsLease)?
    public var isPresented: Bool { opening != nil || child != nil }

    public init(_ content: Content, ui: LinuxUIThread, changed: @escaping (State) -> Void) {
        self.content = content
        self.ui = ui
        self.changed = changed
    }

    public func show() {
        guard opening == nil, child == nil else { return }
        guard case .editor(let input) = content else {
            launch(arguments: ["--permissions"])
            return
        }
        guard let target = input.settingsRuntime else { changed(.unavailable); return }
        if case .current(let core) = target {
            guard !core.isOpen, !core.runtime.condition.releaseIsUnconfirmed else { changed(.unavailable); return }
            changed(.opening)
            core.setRecording(true)
            editing = core
            input.current?.wake()
            changed(.open)
            launch(arguments: [])
            return
        }
        guard let runtime = target.legacy else { changed(.unavailable); return }
        let request = UUID()
        opening = request
        changed(.opening)
        runtime.acquireInteractiveSettings { [weak self] result in
            self?.ui.post { [weak self] in
                guard let self, self.opening == request else {
                    if case .acquired(let lease) = result { runtime.releaseInteractiveSettings(lease) }
                    return
                }
                self.opening = nil
                guard case .acquired(let lease) = result else { self.changed(.unavailable); return }
                guard runtime.permitsInteractiveSettingsPresentation(lease) else {
                    runtime.releaseInteractiveSettings(lease)
                    self.changed(.unavailable)
                    return
                }
                self.held = (runtime, lease)
                input.current?.wake()
                self.changed(.open)
                self.launch(arguments: [])
            }
        }
    }

    /// Send only the current keycaps, never keystrokes or modifier state.
    public func refreshLegend() {
        guard let keyLabels else { return }
        let legend = KeyLegends.current
        let labels = Dictionary(uniqueKeysWithValues: KeyLegend.printableKeys.map { ($0, legend.glyph(forKey: $0)) })
        if let data = try? JSONSerialization.data(withJSONObject: labels) { keyLabels.send(data) }
    }

    private func launch(arguments: [String]) {
        guard let folder = linuxProgramFolder() else { finish(.failed); return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: folder + "/arpino-settings")
        process.arguments = ["--owner-pid", String(ProcessInfo.processInfo.processIdentifier)] + arguments
        if case .editor = content {
            keyLabels = LinuxWindowFeed()
            refreshLegend()
        }
        defer { try? keyLabels?.input.close() }
        process.standardInput = keyLabels?.input ?? FileHandle.nullDevice
        process.terminationHandler = { [weak self] ended in
            self?.ui.post { [weak self] in
                guard let self, self.child === ended else { return }
                let failed = ended.terminationReason != .exit || ended.terminationStatus != 0
                self.finish(failed ? .failed : .closed)
            }
        }
        do {
            try process.run()
            child = process
            if case .permissions = content { changed(.open) }
        } catch {
            finish(.failed)
        }
    }

    private func finish(_ state: State) {
        child = nil
        keyLabels?.close()
        keyLabels = nil
        if let editing {
            self.editing = nil
            editing.setRecording(false)
            if case .editor(let input) = content { input.current?.resynchronize() }
        }
        if let (runtime, lease) = held {
            held = nil
            runtime.releaseInteractiveSettings(lease)
            if case .editor(let input) = content { input.current?.wake() }
        }
        changed(state)
    }

    /// Never let a stale close event resume a locked or terminating session.
    public func close() {
        opening = nil
        if let child, child.isRunning { child.terminate() }
        finish(.closed)
    }
}
