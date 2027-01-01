import ArpinoLinuxLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// Asks KWin, the only party on Wayland that knows, through a small script
/// inside it. Each answer is a position KWin read after the question reached
/// it. The script is loaded when a tap may be starting or a session is open,
/// and unloaded a moment after. It reports app changes while loaded, and reads
/// the pointer only when asked.
public final class LinuxKWinCursor: LinuxCursorSource, @unchecked Sendable {
    /// Between a tap and what follows it, the script stays.
    private static let linger: UInt64 = 1_500_000_000

    private let inquiry: LinuxCursorInquiry
    public let windows: LinuxWindowInquiry
    private let state = NSCondition()
    // Under `state`.
    private var needed = false
    private var neededUntil: UInt64 = 0
    private var stopping = false
    private var finished = false

    private let onFrontAppChange: @Sendable (Int32) -> Void
    private let wake: LinuxWakeUp
    private var link: OpaquePointer!
    /// Cursor thread.
    private var watch = LinuxScriptWatch()

    /// - Parameter onTrouble: any thread. KWin keeps failing to answer (true),
    ///   or does again (false).
    /// - Parameter onFrontAppChange: the cursor's own thread, while the script
    ///   is loaded. The matching target number, or zero for an unrelated app.
    public init(onTrouble: @escaping @Sendable (Bool) -> Void = { _ in },
                onFrontAppChange: @escaping @Sendable (Int32) -> Void = { _ in }) throws {
        let wake = LinuxWakeUp()
        self.wake = wake
        self.onFrontAppChange = onFrontAppChange
        inquiry = LinuxCursorInquiry(onAsk: { wake.signal() }, onTrouble: onTrouble)
        windows = LinuxWindowInquiry(onAsk: { wake.signal() })
        let handler: ArpinoCursorHandler = { context, number, x, y in
            let cursor = Unmanaged<LinuxKWinCursor>.fromOpaque(context!).takeUnretainedValue()
            if cursor.inquiry.answer(UInt32(number), x: x, y: y) { cursor.watch.answered() }
        }
        let window: ArpinoWindowHandler = { context, number, response in
            let cursor = Unmanaged<LinuxKWinCursor>.fromOpaque(context!).takeUnretainedValue()
            guard let response else { cursor.windows.invalidate(number); return }
            let values = try? JSONDecoder().decode([Double].self, from: Data(String(cString: response).utf8))
            var frame: DesktopRect?
            var client: LinuxWindowClient?
            if let values, values.count == 11 {
                frame = DesktopRect(x: values[0], y: values[1], width: values[2], height: values[3])
                if let pid = Int32(exactly: values[4]) {
                    let content = DesktopRect(x: values[5], y: values[6], width: values[7], height: values[8])
                    client = LinuxWindowClient(pid: pid, frame: content,
                                               bufferOrigin: DesktopPoint(x: values[9], y: values[10]))
                }
            }
            cursor.windows.answer(number, frame: frame, client: client)
            cursor.watch.answered()
        }
        let frontApp: ArpinoFrontAppHandler = { context, number in
            Unmanaged<LinuxKWinCursor>.fromOpaque(context!).takeUnretainedValue().onFrontAppChange(number)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        try withReason { arpino_cursor_open(&link, handler, window, frontApp, linuxKWinScript, context, $0, $1) }
        Thread { [self] in
            Thread.current.name = "arpino.cursor"
            run()
        }.start()
    }

    /// Unloads the script and ends the thread. Waits, but not for long.
    public func stop() {
        state.lock()
        stopping = true
        wake.signal()
        let limit = Date(timeIntervalSinceNow: 1)
        while !finished, state.wait(until: limit) {}
        state.unlock()
    }

    public func setNeeded(_ value: Bool) {
        state.lock()
        let changes = needed != value
        needed = value
        if changes { neededUntil = nowNanoseconds() + Self.linger }
        state.unlock()
        if changes { wake.signal() }
    }

    public func position(within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        keepAwhile()
        return inquiry.ask(within: limit)
    }

    public func position(
        reaching x: Int32, _ y: Int32, within limit: TimeInterval
    ) -> (x: Int32, y: Int32)? {
        keepAwhile()
        return inquiry.ask(reaching: x, y, within: limit)
    }

    private func keepAwhile() { state.withLock { neededUntil = nowNanoseconds() + Self.linger } }

    // MARK: The cursor thread

    private var owesSince: UInt64? {
        let since = arpino_cursor_owes_since(link)
        return since == 0 ? nil : since * 1000
    }

    private func run() {
        while true {
            let now = nowNanoseconds()
            let (wanted, ending, until) = state.withLock {
                (!stopping && (needed || now < neededUntil), stopping, needed ? UInt64.max : neededUntil)
            }
            let wasRunning = arpino_cursor_is_running(link) != 0
            if wasRunning, !wanted { _ = arpino_cursor_stop(link) }
            guard !ending, arpino_cursor_process(link) >= 0 else { break }
            // A silent script is replaced; the next question goes to the new one.
            if let since = owesSince, watch.isOverdue(since: since, at: nowNanoseconds()) { _ = arpino_cursor_stop(link) }
            // Stopped just now, or lost with a KWin that ended or started anew.
            if wasRunning, arpino_cursor_is_running(link) == 0 {
                windows.invalidate()
                inquiry.disconnected()
            }
            if wanted, arpino_cursor_is_running(link) == 0, nowNanoseconds() >= watch.nextStart,
               arpino_cursor_start(link) < 0 { watch.didNotStart(at: nowNanoseconds()) }
            let isRunning = arpino_cursor_is_running(link) != 0
            if arpino_cursor_can_ask(link) != 0 {
                if let question = windows.take() {
                    if arpino_cursor_ask_window(link, question.number, question.command) < 0 { break }
                } else if let number = inquiry.take(), arpino_cursor_ask(link, Int32(number)) < 0 { break }
            }

            var descriptor: Int32 = -1, events: Int32 = 0, deadline = UInt64.max
            _ = arpino_cursor_poll_info(link, &descriptor, &events, &deadline)
            if let since = owesSince { deadline = min(deadline, watch.givesUp(since: since) / 1000) }
            if isRunning {
                // Wake to unload once nobody needs readings any more.
                deadline = min(deadline, until == .max ? .max : until / 1000)
            } else if wanted {
                deadline = min(deadline, watch.nextStart / 1000)
            }
            var descriptors = [
                pollfd(fd: wake.descriptor, events: Int16(POLLIN), revents: 0),
                pollfd(fd: descriptor, events: Int16(events), revents: 0),
            ]
            var timeout: Int32 = -1
            if deadline != .max {
                let time = nowNanoseconds() / 1000
                timeout = deadline <= time ? 0 : Int32(min((deadline - time) / 1000 + 1, 60_000))
            }
            _ = poll(&descriptors, 2, timeout)
            wake.clear()
        }
        windows.invalidate()
        arpino_cursor_close(link)
        inquiry.finish()
        state.lock()
        stopping = true
        finished = true
        state.broadcast()
        state.unlock()
    }
}
