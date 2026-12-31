import ArpinoLinuxLogic
import ArpinoLinuxNative
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// Only the private KWin in pause-check.sh. It already has an assignment
/// and activates it through KGlobalAccel, without sending a single key.
func checkPauseShortcut(restoring: Bool) -> Int32 {
    let env = ProcessInfo.processInfo.environment
    guard env["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true,
          env["ARPINO_KWIN_OPTION"] == "", let home = env["HOME"], env["XDG_RUNTIME_DIR"] == home + "/run"
    else { report("Pause shortcut", "skipped", "requires pause-check.sh"); return 3 }
    do {
        guard let data = loadPackagedLinuxDefault(), let configuration = ConfigurationCompiler
            .compileCompleteDocument(ConfigurationDocument(data: data), requestedPlatform: .linux).normalizedConfiguration,
              let preferred = LinuxPauseShortcutStore.preferredTrigger(configuration.pauseToggleShortcut())
        else { throw Failed("no default binding") }
        try require(arpino_forbid_dumps() == 0, "could not apply the real listener protections")
        let portal = restoring ? arpino_pause_open(nil) : arpino_pause_open(preferred)
        guard let portal else { throw Failed("no portal") }
        defer { arpino_pause_close(portal) }
        let end = nowNanoseconds() + 8_000_000_000
        var ready = false
        while nowNanoseconds() < end {
            var label: UnsafePointer<CChar>?
            let result = arpino_pause_process(portal, &label)
            guard result >= 0, let label else { throw Failed("portal error \(result)") }
            if !ready && label.pointee != 0 {
                try require(String(cString: label) == "Ctrl+Alt+Shift+P", "different shortcut")
                ready = true
                report("Pause shortcut", "ready", restoring ? "restored" : "bound")
            }
            if ready && result == 1 {
                report("Pause shortcut", "passed", restoring ? "restored and activated" : "bound and activated")
                return 0
            }
            var fd: Int32 = -1, events: Int32 = 0, deadline = UInt64.max
            try require(arpino_pause_poll_info(portal, &fd, &events, &deadline) == 0, "bus closed")
            var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
            _ = poll(&descriptor, 1, 100)
        }
        throw Failed("no activation before timeout")
    } catch {
        report("Pause shortcut", "FAILED", "\(error)")
        return 1
    }
}
