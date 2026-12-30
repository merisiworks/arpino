import CoreGraphics

/// Every event that Arpino posts carries this number, so that Arpino knows its own events when macOS sends them back.
enum MacEventIdentity {
    static let sourceMarker: UInt64 = 0x4D45_5249_5349_5052
}

extension CGEvent {
    /// Arpino posted this event.
    var isFromArpino: Bool {
        UInt64(bitPattern: getIntegerValueField(.eventSourceUserData)) == MacEventIdentity.sourceMarker
    }
}
