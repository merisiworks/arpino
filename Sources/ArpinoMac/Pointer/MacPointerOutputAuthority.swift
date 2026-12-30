import ArpinoCore

/// Whether the output is open, and with which permission, displays and generations. An event is posted only if it was
/// planned with the same ones.
struct MacPointerOutputAuthority: Equatable, Sendable {
    /// Pointer Actions is on.
    let isOpen: Bool
    let capabilityGeneration: UInt64
    let displaySnapshot: DisplaySnapshot
    let hasPermission: Bool

    /// Whether a planned event may be posted at all.
    var isReady: Bool {
        isOpen &&
            hasPermission &&
            capabilityGeneration > 0 &&
            displaySnapshot.generation > 0 &&
            !displaySnapshot.displays.isEmpty
    }

    /// Whether nothing has changed since an event was planned.
    func matches(_ generations: PointerEffectGenerations) -> Bool {
        generations.capability == capabilityGeneration &&
            generations.display == displaySnapshot.generation
    }

    func hasDisplay(at location: DesktopPoint) -> Bool {
        displaySnapshot.displays.contains { $0.frame.contains(location) }
    }

    /// Where an event for this location is posted: always at a whole point. Nil if no display is there, or if the
    /// display has no whole point.
    func wholePoint(for location: DesktopPoint) -> DesktopPoint? {
        displaySnapshot.displays.first { $0.frame.contains(location) }?.frame.wholePoint(nearest: location)
    }
}
