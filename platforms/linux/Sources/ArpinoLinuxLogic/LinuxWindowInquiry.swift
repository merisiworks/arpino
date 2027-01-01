import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// One bounded question at a time on the existing cursor link. Only the
/// compositor thread uses take/answer. Window IDs outlive individual questions.
public final class LinuxWindowInquiry: LinuxWindowSource, @unchecked Sendable {
    public struct Question: Sendable {
        public let number: Int32
        public let command: String
        fileprivate let startsObservation: Bool
        fileprivate let isFocusTarget: Bool
    }

    private let condition = NSCondition()
    private let onAsk: @Sendable () -> Void
    private let limit: TimeInterval
    private var watch: (id: Int32, changed: @Sendable () -> Void)?
    private var windowClient: LinuxWindowClient?
    private var serial: Int32 = 0
    private var waiting: Question?
    private var taken = false
    private var response: (number: Int32, frame: DesktopRect?)?

    public init(limit: TimeInterval = 0.1, onAsk: @escaping @Sendable () -> Void) {
        self.limit = limit
        self.onAsk = onAsk
    }

    public func watch(_ id: Int32, changed: @escaping @Sendable () -> Void) -> DesktopRect? {
        ask(id, command: "watch", starting: changed)?.frame
    }

    public func check(_ id: Int32, at point: DesktopPoint, cursorAt: DesktopPoint? = nil) -> DesktopRect? {
        guard point.isFinite, cursorAt?.isFinite != false else { return nil }
        return ask(id, command: "check", point: point, cursorAt: cursorAt)?.frame
    }

    public func unwatch(_ id: Int32) {
        _ = ask(id, command: "end")
    }

    public func client(_ id: Int32) -> LinuxWindowClient? {
        condition.withLock { watch?.id == id ? windowClient : nil }
    }

    /// Ask KWin to remember the window at a planned pointer destination.
    /// This is independent of Window Grid. A busy or missing script never
    /// grants an exception for a later change of focus.
    public func focusTarget(at pixel: WindowsPhysicalPixel, in layout: LinuxDisplayLayout) -> Int32? {
        // Core spaces monitors apart. Only KWin's logical position of the
        // actual device pixel is meaningful to workspace.windowAt.
        guard let point = layout.logicalPoint(of: pixel) else { return nil }
        return ask(0, command: "target", point: DesktopPoint(x: point.x, y: point.y))?.number
    }

    private func ask(
        _ id: Int32, command: String, point: DesktopPoint? = nil, cursorAt: DesktopPoint? = nil,
        starting: (@Sendable () -> Void)? = nil
    ) -> (number: Int32, frame: DesktopRect?)? {
        let targeting = command == "target"
        let end = Date(timeIntervalSinceNow: targeting ? min(limit, 0.05) : limit)
        condition.lock()
        defer { condition.unlock() }
        // A focus exception is optional. It must never prevent a window
        // observation or block a final hit test before a press.
        let preempt = !targeting && waiting?.isFocusTarget == true
        guard waiting == nil || preempt, targeting || id > 0 else { return nil }
        if let starting {
            watch = (id, starting)
            windowClient = nil
        }
        guard targeting || watch?.id == id else { return nil }
        if command == "end" { watch = nil; windowClient = nil }
        serial = serial == .max ? 1 : serial + 1
        let number = serial
        let coordinates = [point, cursorAt].compactMap { $0 }.map { " \($0.x) \($0.y)" }.joined()
        waiting = Question(number: number, command: "\(number) \(command) \(id)\(coordinates)",
                           startsObservation: starting != nil, isFocusTarget: targeting)
        taken = false
        response = nil
        if preempt { condition.broadcast() }
        condition.unlock()
        onAsk()
        condition.lock()
        while waiting?.number == number, response == nil, condition.wait(until: end) {}
        guard waiting?.number == number else { return nil }
        waiting = nil
        guard targeting || watch?.id == id else { return nil }
        return response
    }

    public func take() -> Question? {
        condition.withLock {
            guard let waiting, !taken else { return nil }
            taken = true
            return waiting
        }
    }

    public func answer(_ number: Int32, frame: DesktopRect?, client: LinuxWindowClient? = nil) {
        condition.withLock {
            guard let question = waiting, question.number == number, taken, response == nil else { return }
            // Only the initial observation can establish the owner and client
            // rectangle. A failed hit test must not clear or replace them.
            if question.startsObservation { windowClient = client }
            response = (number, windowClient == client ? frame : nil)
            condition.broadcast()
        }
    }

    /// A change of focus or geometry, or the loss of the script itself.
    /// Revoke on receipt, even if the user switches right back.
    public func invalidate(_ id: Int32? = nil) {
        let notify = condition.withLock { () -> (@Sendable () -> Void)? in
            guard id == nil || watch?.id == id else { return nil }
            let changed = watch?.changed
            watch = nil
            windowClient = nil
            waiting = nil
            response = nil
            condition.broadcast()
            return changed
        }
        notify?()
    }
}
