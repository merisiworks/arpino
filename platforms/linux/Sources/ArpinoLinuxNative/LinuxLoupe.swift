import struct ArpinoCore.OverlayFrame
import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc

public enum LinuxLoupeState: Equatable, Sendable {
    case hidden, available, choosing, sharing(String), failed
}

/// Display sharing is never restored from a profile. Only an explicit action
/// in the tray can ask the desktop to start the chooser. All work is on the
/// UI loop. The keyboard and pointer workers never see a video frame.
public final class LinuxLoupe: @unchecked Sendable {
    private let compositor: LinuxCompositor
    private var portal: OpaquePointer?
    private var output: String?
    private var zoom: Double?
    private var eligible = false
    private var view: View?
    private var expired: LinuxLoupePlan?
    public var onState: (LinuxLoupeState) -> Void = { _ in }
    public private(set) var state = LinuxLoupeState.hidden {
        didSet { if oldValue != state { onState(state) } }
    }

    private struct View {
        var frame: OverlayFrame
        let monitor: WindowsMonitorRecord
        let plan: LinuxLoupePlan
        var refresh: LinuxLoupeRefresh
        var streaming = false
    }

    public init(compositor: LinuxCompositor) { self.compositor = compositor }
    deinit { arpino_cast_close(portal) }

    public func configure(zoom: Double?, listening: Bool) {
        self.zoom = zoom
        eligible = listening && zoom != nil
        if !eligible { close() }
        else if state == .hidden { state = .available }
    }

    public func choose() {
        guard eligible, portal == nil, view == nil else { return }
        portal = arpino_cast_open()
        state = portal == nil ? .failed : .choosing
    }

    public func close() { finish(failed: false) }

    private func finish(failed: Bool) {
        let old = view
        hide()
        arpino_cast_close(portal)
        portal = nil
        output = nil
        if let old { _ = standard(old) }
        state = eligible ? (failed ? .failed : .available) : .hidden
    }

    public func hide() {
        if let portal, view?.streaming == true { _ = arpino_cast_select(portal, nil) }
        view = nil
        expired = nil
    }

    private func standard(_ view: View) -> Bool {
        compositor.show(view.frame, on: view.monitor, commands: LinuxCoreDrawList.commands(for: view.frame))
    }

    public func show(_ frame: OverlayFrame, monitor: WindowsMonitorRecord, commands: [WindowsDrawCommand]) -> Bool {
        guard eligible, let zoom, let portal, let output, monitor.deviceName == output,
              let plan = LinuxLoupePlan(frame, magnification: zoom) else {
            hide()
            return compositor.show(frame, on: monitor, commands: commands)
        }
        if expired == plan { return compositor.show(frame, on: monitor, commands: commands) }
        if view?.plan == plan {
            view?.frame = frame
        } else {
            hide()
            view = View(frame: frame, monitor: monitor, plan: plan,
                        refresh: LinuxLoupeRefresh(start: nowNanoseconds()))
        }
        var when: UInt64 = 0
        let sample = arpino_cast_pixels(portal, &when)
        if compositor.showLoupe(frame, output: output, plan: plan, pixels: sample) { return true }
        hide()
        return compositor.show(frame, on: monitor, commands: commands)
    }

    private func selectedOutput(for share: ArpinoCastSource) -> String? {
        guard let layout = compositor.layout else { return nil }
        let matches = layout.entries.filter { entry in
            let output = entry.output
            guard share.hasPosition != 0 || layout.entries.count == 1 else { return false }
            if share.hasPosition != 0, share.x != output.logicalX || share.y != output.logicalY { return false }
            if share.hasSize != 0, share.width != output.logicalWidth || share.height != output.logicalHeight {
                return false
            }
            return true
        }
        return matches.count == 1 ? matches.first?.output.name : nil
    }

    private func refresh(_ portal: OpaquePointer) {
        guard var view, let output else { return }
        let now = nowNanoseconds(), plan = view.plan
        if !view.streaming {
            guard now >= view.refresh.deadline else { return }
            let r = plan.source
            var crop = ArpinoCastRegion(x: Int32(r.x), y: Int32(r.y), width: Int32(r.width), height: Int32(r.height),
                                        displayWidth: plan.width, displayHeight: plan.height)
            guard arpino_cast_select(portal, &crop) == 0 else { finish(failed: true); return }
            view.streaming = true
        }
        var when: UInt64 = 0
        let sample = arpino_cast_pixels(portal, &when)
        let step = view.refresh.step(now: now, sample: when)
        self.view = view
        switch step {
        case .wait:
            break
        case .restoreGrid:
            hide()
            expired = plan
            _ = standard(view)
        case .paint, .request:
            // Recommitting the layer damages the output even if the app
            // below is idle. The sample itself must still come from KWin.
            guard compositor.showLoupe(view.frame, output: output, plan: plan, pixels: sample) else {
                finish(failed: true)
                return
            }
        }
    }

    public func source() -> LinuxUIThread.Source {
        LinuxUIThread.Source(wait: { [self] in
            guard let portal else { return ([], .max) }
            var fd: Int32 = -1, events: Int32 = 0, video: Int32 = -1, deadline = UInt64.max
            guard arpino_cast_poll_info(portal, &fd, &events, &video, &deadline) == 0 else { return ([], 0) }
            var fds = [(fd, Int16(events))]
            if video >= 0 { fds.append((video, Int16(POLLIN))) }
            let refresh = view.map { $0.refresh.deadline / 1000 } ?? .max
            return (fds, min(refresh, deadline))
        }, process: { [self] in
            guard let portal else { return true }
            var selected = ArpinoCastSource()
            let result = arpino_cast_process(portal, &selected)
            if result < 0 {
                finish(failed: result != -ECANCELED)
            } else if result > 0 {
                if output == nil {
                    guard let name = selectedOutput(for: selected) else { finish(failed: true); return true }
                    output = name
                    state = .sharing(name)
                }
                refresh(portal)
            }
            return true
        }, onBroken: { [weak self] in self?.close() })
    }
}
