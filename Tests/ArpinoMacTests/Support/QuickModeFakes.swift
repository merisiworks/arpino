import ApplicationServices

@testable import ArpinoCore
@testable import ArpinoMac

// Everything around the provider of Quick Mode, as a test arranges it.

/// A page that scrolls, with one button on it. The time is the clock of the test.
final class ScrollingPage: @unchecked Sendable {
    /// The button is element 2.
    let app = FakeTargetApp()
    /// What the listener of Arpino has noted.
    let motion: PageMotion
    var clock: Locked<UInt64> { app.clock }

    init() {
        motion = PageMotion(now: { [clock = app.clock] in clock.value })
        app.addWindow(ManualWindow.frame)
        app.add(kAXButtonRole, DesktopRect(x: 150, y: 400, width: 70, height: 36))
    }

    /// Where the button is now.
    var button: DesktopRect { app.elements[2]!.frame! }

    /// The app in front moves the page up. Without a number, by more than the height of the button.
    func move(by points: Double = 40) { app.move(2, by: 0, -points) }
}

extension RuntimeQuickModeProviding {
    /// A search of the whole window.
    func discover(
        sessionGeneration: UInt64, scope: DesktopRect,
        completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void
    ) {
        discover(sessionGeneration: sessionGeneration, scope: scope, area: nil, completion: completion)
    }
}

// MARK: The answers of the provider

extension RuntimeQuickModeDiscovery {
    /// The labels. Nil if the search gave none.
    var labels: QuickModeCatalogRequest? {
        if case let .complete(labels) = self { labels } else { nil }
    }
}
