// arpino-selftest: checks the Linux layer of Arpino.
//
//   (nothing)          every check that needs no desktop: fake keyboards KWin
//                      does not open, and Arpino's own devices held back
//   --only <text>      the checks whose name contains the text
//   --save-overlay <folder>   keeps what the grid would draw, as JSON
//   --show-overlay <folder>   draws that on the compositor of WAYLAND_DISPLAY
//   --opening-check <folder>  runs both grid openings on the isolated compositor
//                      (a nested KWin; scripts/linux/overlay-pictures.sh)
//   --ask-pointer      how fast the compositor of WAYLAND_DISPLAY tells where
//                      the pointer is; moves and presses nothing
//   --live-desktop     the two things only the real desktop can show; see
//                      LiveDesktop.swift for when it refuses
//
// Results are one JSON object per line.
import CArpinoLinux
import Dispatch
import Foundation
import Glibc

setvbuf(stdout, nil, Int32(_IOLBF), 0)
let arguments = Array(CommandLine.arguments.dropFirst())

func report(_ name: String, _ result: String, _ detail: String) {
    let object = ["check": name, "result": result, "detail": detail]
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: data, as: UTF8.self))
}

switch arguments.first {
case "--portal-peer" where arguments.count == 1: exit(arpino_portal_peer())
case "--child":
    runChild()
case "--show-overlay" where arguments.count == 2:
    exit(showOverlayCommands(from: arguments[1]))
case "--opening-check" where arguments.count == 2:
    exit(checkGridOpenings(from: arguments[1]))
case "--quick-check":
    exit(checkWindowGrid(quick: true))
case "--public-controls" where arguments.count == 2:
    exit(checkPublicControls(arguments[1]))
case "--public-surfaces" where arguments.count == 1:
    exit(checkPublicSurfaces())
case "--render-public" where arguments.count == 2:
    exit(publicOverlayPictures(in: arguments[1]))
case "--settings-fixture" where arguments.count == 1:
    exit(settingsFixture())
case "--qt-quick-check":
    exit(checkWindowGrid(qt: true))
case "--window-check":
    exit(checkWindowGrid())
case "--monitor-check" where arguments.count == 2:
    exit(checkWindowGrid(expectedOutput: arguments[1]))
case "--quick-monitor-check" where arguments.count == 2:
    exit(checkWindowGrid(quick: true, expectedOutput: arguments[1]))
case "--legend-check":
    exit(checkKeyboardLegends())
case "--layout-check":
    exit(checkLayoutVariants())
case "--guide-check":
    exit(checkGuide())
case "--pause-check" where arguments.count == 2:
    exit(checkPauseShortcut(restoring: arguments[1] == "restore"))
case "--ask-pointer":
    exit(askPointer())
case "--live-desktop":
    exit(runLiveDesktop())
default:
    break
}

func run(_ check: Check) -> Bool {
    do {
        report(check.name, "passed", try check.run())
        return true
    } catch {
        report(check.name, "FAILED", "\(error)")
        return false
    }
}

// One check, in a process of its own (see below).
if arguments.count == 2, arguments[0] == "--one", let index = Int(arguments[1]), checks.indices.contains(index) {
    alarm(60)  // a hang ends the process, and with it every device it made
    exit(run(checks[index]) ? 0 : 1)
}

// Never beside a running Arpino, which would hear nothing but could be
// disturbed by the extra devices.
if let folder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"],
   arpino_lock_file(folder + "/arpino.lock") < 0 {
    report("start", "skipped", "Arpino is running; quit it first")
    exit(3)
}

// Capturing the overlay uses a fake keyboard and creates a virtual mouse.
// The later rendering steps only replay its saved drawing commands.
if arguments.count == 2, arguments.first == "--save-overlay" {
    exit(saveOverlayCommands(to: arguments[1]))
}

// Each check gets its own process, so a crash costs one check and nothing it
// made survives; four run at a time.
let only = arguments.count == 2 && arguments[0] == "--only" ? arguments[1] : ""
let chosen = checks.indices.filter { only.isEmpty || checks[$0].name.contains(only) }
let slots = DispatchSemaphore(value: 4), all = DispatchGroup(), lock = NSLock()
var failures = 0
for index in chosen {
    // The devices the other checks make would wake it, and the hundreds of the
    // one before it come between the taps of others.
    if ["idle cost", "other devices"].contains(where: checks[index].name.hasPrefix) { all.wait() }
    slots.wait()
    all.enter()
    DispatchQueue.global().async {
        defer { slots.signal(); all.leave() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        process.arguments = ["--one", "\(index)"]
        do { try process.run() } catch {
            lock.withLock { failures += 1; report(checks[index].name, "FAILED", "could not run: \(error)") }
            return
        }
        process.waitUntilExit()
        lock.withLock {
            if process.terminationReason != .exit { report(checks[index].name, "FAILED", "ended by signal \(process.terminationStatus)") }
            if process.terminationStatus != 0 { failures += 1 }
        }
    }
}
all.wait()
report("total", failures == 0 ? "passed" : "FAILED", "\(chosen.count - failures) of \(chosen.count) checks passed")
exit(failures == 0 ? 0 : 1)
