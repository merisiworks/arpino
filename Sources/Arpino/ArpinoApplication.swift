import AppKit

/// The application object. While a menu is open, each key comes by here before AppKit's menu gets it.
final class ArpinoApplication: NSApplication {
    /// Says whether an item of the open menu has taken this key.
    var menuTakesKey: @MainActor (NSEvent) -> Bool = { _ in false }

    override func nextEvent(
        matching mask: NSEvent.EventTypeMask, until expiration: Date?, inMode mode: RunLoop.Mode, dequeue: Bool
    ) -> NSEvent? {
        let event = super.nextEvent(matching: mask, until: expiration, inMode: mode, dequeue: dequeue)
        guard dequeue, mode == .eventTracking, let event, event.type == .keyDown, menuTakesKey(event) else {
            return event
        }
        return nil
    }
}
