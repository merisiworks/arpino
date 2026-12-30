import AppKit

/// Notices that the person moves the mouse while Arpino moves an item. The item must then be let go.
///
/// macOS gives an app copies of the events of the other apps, and of its own ones before it handles them. It never
/// waits for the app, so this cannot hold up the mouse. The clicks of the person come through the event tap.
final class MacMouseWatch: Sendable {
    /// What this asks AppKit for. A test brings the movements itself.
    struct Monitors: Sendable {
        /// Calls the handler for each movement of the pointer. Returns what must be removed later.
        let add: @MainActor (@escaping @MainActor (_ isFromArpino: Bool) -> Void) -> [Any]
        let remove: @MainActor (Any) -> Void
    }

    @MainActor private var running: [Any] = []
    private let monitors: Monitors
    private let mouseWasMoved: @Sendable () -> Void

    init(_ monitors: Monitors, mouseWasMoved: @escaping @Sendable () -> Void) {
        self.monitors = monitors
        self.mouseWasMoved = mouseWasMoved
    }

    /// The kernel calls this under its lock, each time that Arpino begins to move an item and that such a drag is over.
    func itemMoves(_ itMoves: Bool) {
        DispatchQueue.main.async { [self] in
            running.forEach(monitors.remove)
            running = itMoves ? monitors.add { [mouseWasMoved] in if !$0 { mouseWasMoved() } } : []
        }
    }
}

extension MacMouseWatch.Monitors {
    /// While a button is down, macOS can report a movement as a drag.
    private static let movements: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
    ]

    static let live = MacMouseWatch.Monitors(
        add: { moved in
            let isFromArpino: @MainActor (NSEvent) -> Bool = { $0.cgEvent?.isFromArpino ?? false }
            let others = NSEvent.addGlobalMonitorForEvents(matching: movements) { moved(isFromArpino($0)) }
            let own = NSEvent.addLocalMonitorForEvents(matching: movements) { event in
                moved(isFromArpino(event))
                return event
            }
            return [others, own].compactMap { $0 }
        },
        remove: { NSEvent.removeMonitor($0) })
}
