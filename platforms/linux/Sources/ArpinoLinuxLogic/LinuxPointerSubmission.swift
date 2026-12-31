import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// A fresh connection for one selection. The map and every relevant modifier
/// must be known. A latched or locked Shift never counts as a held Shift.
public protocol LinuxSelectionShiftProbe: AnyObject, Sendable {
    func isNeutral() -> Bool
    func hasOnlyShift(waitForPress: Bool) -> Bool
}

/// Arpino's own mouse, as the system calls behind it.
public struct LinuxPointerPort: Sendable {
    /// Sends one frame. False when the kernel refused it.
    public var write: @Sendable ([LinuxPointerEvent]) -> Bool
    /// Removes the mouse, so that the kernel lets every button on it go. Must
    /// not wait for a `write` that is under way. Returns once the mouse is gone.
    public var remove: LinuxOutputGate.Remove
    public var isRemoved: @Sendable () -> Bool
    /// Makes a new mouse. Only called when the last one was removed.
    public var restore: @Sendable () -> Bool

    public init(
        write: @escaping @Sendable ([LinuxPointerEvent]) -> Bool,
        remove: @escaping LinuxOutputGate.Remove, isRemoved: @escaping @Sendable () -> Bool,
        restore: @escaping @Sendable () -> Bool
    ) {
        self.write = write
        self.remove = remove
        self.isRemoved = isRemoved
        self.restore = restore
    }
}

/// Everything Arpino's mouse sends goes through here, one record at a time.
///
/// Each press, move and scroll passes `LinuxOutputGate.submit` with the epoch
/// in which it was planned. So once `LinuxOutputGate.revoke` has returned,
/// nothing but releases goes out, however far Core had come with a click.
public final class LinuxPointerSubmission: SelectionModifierDevice, @unchecked Sendable {
    private let port: LinuxPointerPort
    private let gate: LinuxOutputGate
    private let layout: @Sendable () -> LinuxDisplayLayout?
    private let cursor: any LinuxCursorSource
    private let limits: (reading: TimeInterval, confirmation: TimeInterval)
    /// Tells the guard that a write begins (true) or is done (false).
    private let onWrite: @Sendable (Bool) -> Void
    /// A write failed and the mouse was removed: listening must start anew.
    private let onBroken: @Sendable () -> Void

    private let lock = NSLock()
    private var mapper = LinuxPointerMapper()
    private var lastTarget: LinuxPointerTarget?
    private var heldButtons: Set<UInt16> = []
    private let makeShiftProbe: (@Sendable () -> (any LinuxSelectionShiftProbe)?)?
    private struct HeldShift {
        enum Phase { case waiting, held, verified, pressed }
        let owner: PointerEffectRequest
        let epoch: UInt64
        let probe: any LinuxSelectionShiftProbe
        let expires: DispatchTime
        var phase = Phase.waiting
    }
    private var shift: HeldShift?

    public init(
        port: LinuxPointerPort, gate: LinuxOutputGate, cursor: any LinuxCursorSource,
        layout: @escaping @Sendable () -> LinuxDisplayLayout?,
        readingLimit: TimeInterval, confirmationLimit: TimeInterval,
        makeShiftProbe: (@Sendable () -> (any LinuxSelectionShiftProbe)?)? = nil,
        onWrite: @escaping @Sendable (Bool) -> Void = { _ in },
        onBroken: @escaping @Sendable () -> Void = {}
    ) {
        self.port = port
        self.gate = gate
        self.cursor = cursor
        self.layout = layout
        self.makeShiftProbe = makeShiftProbe
        limits = (readingLimit, confirmationLimit)
        self.onWrite = onWrite
        self.onBroken = onBroken
    }

    // MARK: Sending

    private func send(_ record: WindowsMouseInput, selection: PointerEffectRequest? = nil) -> Bool {
        let layout = record.flags & WindowsMouseInput.MOUSEEVENTF_MOVE != 0 ? self.layout() : nil
        var isBroken = false
        defer { if isBroken { onBroken() } }
        return lock.withLock {
            let button = LinuxPointerMapper.button(record)
            let isRelease = button?.isDown == false
            if port.isRemoved() {
                // The kernel has let every button go.
                heldButtons = []
                shift = nil
                return isRelease
            }
            if let button {
                // A second down must never replace a press still owed an up,
                // even if the output gate would refuse the new write.
                let held = heldButtons.contains(button.code)
                if button.isDown && held { return false }
                // Shutdown can release a button before Core's cleanup runs.
                // Acknowledge that up without writing to a replacement device
                // or ending an unrelated selection's Shift hold.
                if isRelease && !held { return true }
            }
            if let selection {
                guard record.flags == WindowsMouseInput.MOUSEEVENTF_LEFTDOWN, heldButtons.isEmpty,
                      ownsShift(selection), shift?.phase == .verified else { return false }
                shift?.phase = .pressed
            } else if shift != nil && !isRelease {
                return false
            }
            guard let (frames, target) = mapper.frames(for: record, layout: layout) else { return false }
            for frame in frames {
                // Recorded before the write: a press that may be out is held.
                if let button, button.isDown { heldButtons.insert(button.code) }
                switch write(frame, isRelease: isRelease) {
                case .sent: break
                case .refused:
                    if let button, button.isDown { heldButtons.remove(button.code) }
                    return false
                case .failed:
                    isBroken = !port.isRemoved()
                    remove()
                    heldButtons = []
                    shift = nil
                    return isRelease
                }
                if let button, isRelease { heldButtons.remove(button.code) }
            }
            if isRelease && heldButtons.isEmpty && !releaseShiftLocked() { isBroken = true }
            if let target { lastTarget = target }
            return true
        }
    }

    private func write(_ frame: [LinuxPointerEvent], isRelease: Bool) -> LinuxSubmission {
        onWrite(true)
        defer { onWrite(false) }
        if isRelease { return port.write(frame) ? .sent : .failed }
        guard let epoch = Thread.current.threadDictionary[Self.epochKey] as? UInt64 else { return .refused }
        return gate.submit(plannedIn: epoch, removing: port.remove) { port.write(frame) }
    }

    /// Core asks for permission first, then plans, reads the place and sends,
    /// all on one thread. So the epoch of a plan is kept with the thread. What
    /// was planned before a revocation stays refused even if the gate has been
    /// opened again since.
    private static let epochKey = "arpino.pointer.epoch"
    private func beginPlan() -> Bool {
        Thread.current.threadDictionary[Self.epochKey] = gate.epoch
        return !port.isRemoved()
    }

    // MARK: Quick Mode range selection

    /// One uinput device supplies both edges of Shift and both button
    /// edges. Separate SYN_REPORTs keep button-up ahead of Shift-up.
    private static func shiftEdge(_ down: Bool) -> [LinuxPointerEvent] {
        [LinuxPointerEvent(LinuxPointerMapper.key, LinuxKeyTable.leftShift, down ? 1 : 0)]
    }

    private func ownsShift(_ request: PointerEffectRequest) -> Bool {
        guard let shift, shift.owner == request, shift.expires > .now(),
              let epoch = Thread.current.threadDictionary[Self.epochKey] as? UInt64,
              shift.epoch == epoch, gate.permits(epoch), !port.isRemoved() else { return false }
        return true
    }

    public func prepareShift(for request: PointerEffectRequest, authorize: @Sendable () -> Bool) -> Bool {
        guard request.extendsSelection, request.session.launchMode == .quick,
              request.session.activationScope == .activeWindow, case .moveAndPrimaryClick = request.plan,
              request.completionPolicy == .endSession,
              let epoch = Thread.current.threadDictionary[Self.epochKey] as? UInt64, gate.permits(epoch),
              let probe = makeShiftProbe?(), probe.isNeutral(), authorize() else { return false }
        var broken = false
        defer { if broken { onBroken() } }
        let expires = DispatchTime.now() + .milliseconds(150)
        let sent = lock.withLock {
            guard shift == nil, heldButtons.isEmpty, !port.isRemoved(),
                  epoch == (Thread.current.threadDictionary[Self.epochKey] as? UInt64) else { return false }
            shift = HeldShift(owner: request, epoch: epoch, probe: probe, expires: expires)
            switch write(Self.shiftEdge(true), isRelease: false) {
            case .sent: return true
            case .failed: broken = !port.isRemoved(); remove()
            case .refused: break
            }
            shift = nil
            return false
        }
        guard sent else { return false }
        // Neither a lost compositor reply nor a stalled confirmation may
        // leave a modifier held until the next physical key.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: expires) { [weak self] in
            self?.finishSelection(for: request, expiringAt: expires)
        }
        guard probe.hasOnlyShift(waitForPress: true), lock.withLock({
            guard ownsShift(request), shift?.expires == expires, shift?.phase == .waiting else { return false }
            shift?.phase = .held
            return true
        }) else {
            finishSelection(for: request, expiringAt: expires)
            return false
        }
        return true
    }

    public func shiftIsCurrent(for request: PointerEffectRequest) -> Bool {
        guard let held = lock.withLock({ ownsShift(request) && shift?.phase == .held ? shift : nil }),
              held.probe.hasOnlyShift(waitForPress: false) else { return false }
        return lock.withLock {
            guard ownsShift(request), shift?.expires == held.expires, shift?.phase == .held else { return false }
            shift?.phase = .verified
            return true
        }
    }

    public func pressWithShift(for request: PointerEffectRequest) -> Bool {
        send(WindowsMouseInput(flags: WindowsMouseInput.MOUSEEVENTF_LEFTDOWN, extraInfo: 0), selection: request)
    }

    public func finishSelection(for request: PointerEffectRequest) {
        finishSelection(for: request, expiringAt: nil)
    }

    private func finishSelection(for request: PointerEffectRequest, expiringAt expires: DispatchTime?) {
        let broken = lock.withLock {
            guard shift?.owner == request, expires == nil || expires == shift?.expires else { return false }
            return !releaseAllLocked()
        }
        if broken { onBroken() }
    }

    private func releaseShiftLocked() -> Bool {
        guard shift != nil else { return true }
        shift = nil
        if port.isRemoved() || write(Self.shiftEdge(false), isRelease: true) == .sent { return true }
        remove()
        return false
    }

    // MARK: Letting go (any thread)

    /// Lets every button go: with releases when the mouse is free, or by
    /// removing it when it is not, or when a release fails.
    public func releaseButtons(waitingUpTo limit: TimeInterval = 0.05) {
        guard lock.lock(before: Date(timeIntervalSinceNow: limit)) else { return remove() }
        defer { lock.unlock() }
        _ = releaseAllLocked()
    }

    private func releaseAllLocked() -> Bool {
        guard !port.isRemoved() else { heldButtons = []; shift = nil; return true }
        for button in heldButtons.sorted() {
            guard write([LinuxPointerEvent(LinuxPointerMapper.key, button, 0)], isRelease: true) == .sent
            else { remove(); heldButtons = []; shift = nil; return false }
        }
        heldButtons = []
        return releaseShiftLocked()
    }

    /// Removes the mouse without waiting for anyone, nor for ever for the
    /// kernel. What the guard does.
    public func remove() { _ = LinuxRescue.bounded(port.remove) }

    /// Before listening starts: a mouse that was removed is made again.
    public func restore() -> Bool {
        lock.withLock {
            guard port.isRemoved() else { return true }
            guard port.restore() else { return false }
            mapper = LinuxPointerMapper()
            lastTarget = nil
            heldButtons = []
            shift = nil
            return true
        }
    }

    // MARK: Reading

    private func pixel(_ reading: (x: Int32, y: Int32)?) -> WindowsPhysicalPixel? {
        guard let reading, let layout = layout() else { return nil }
        return LinuxCursorReading.pixel(
            x: reading.x, y: reading.y, lastTarget: lock.withLock { lastTarget }, layout: layout)
    }

    public func device() -> WindowsPointerDevice {
        var device = WindowsPointerDevice(
            send: { [self] in send($0) },
            cursorPixel: { [self] in pixel(cursor.position(within: limits.reading)) },
            facts: { [self] in
                layout().map {
                    WindowsPointerFacts(monitors: $0.monitors, desktop: $0.desktop, buttonsSwapped: false)
                }
            },
            // The assembly adds the session's own permission to this.
            isOutputPermitted: { [self] in beginPlan() },
            // Wayland has no window Arpino's mouse may not click.
            isTargetPermitted: { _ in true },
            cursorPixelNear: { [self] expected in
                guard let target = lock.withLock({ lastTarget }), target.pixel == expected else {
                    return pixel(cursor.position(within: limits.reading))
                }
                guard target.layout == layout(),
                      let actual = cursor.position(reaching: target.readingX, target.readingY,
                                                   within: limits.confirmation),
                      target.layout == layout(), lock.withLock({ lastTarget == target }) else { return nil }
                return LinuxCursorReading.pixel(x: actual.x, y: actual.y, lastTarget: target, layout: target.layout)
            })
        if makeShiftProbe != nil { device.selectionModifier = self }
        return device
    }
}
