import CoreGraphics
import Foundation
import ArpinoCore

/// Where the pointer is now, in the coordinates of Core Graphics. The caller must check that this point is on a screen
/// that Arpino knows.
public func macCurrentQuartzPointerLocation() -> DesktopPoint? {
    guard let location = CGEvent(source: nil)?.location else { return nil }
    return DesktopPoint(x: location.x, y: location.y)
}

/// Everything with which the kernel reaches macOS. The app uses `production`; tests put stand-ins in the place of
/// macOS.
struct MacPointerOutputParts: Sendable {
    let currentPointerLocation: @Sendable () -> DesktopPoint?
    let poster: MacPointerPoster
    let arrivals: MacPointerArrivals
    let mouseMonitors: MacMouseWatch.Monitors
    /// Whether secure typing hides the keyboard now. Then no mode opens, and an open one posts nothing.
    let secureTypingIsOn: @Sendable () -> Bool
    /// Whether a key is held now. It finds a release that the event tap missed, so a held key cannot keep the pointer
    /// moving.
    let keyIsDown: @Sendable (String) -> Bool

    static let production = MacPointerOutputParts(
        currentPointerLocation: { macCurrentQuartzPointerLocation() },
        poster: .live,
        arrivals: .live,
        mouseMonitors: .live,
        secureTypingIsOn: { MacSecureInputNotice.isActiveNow() },
        keyIsDown: { MacInputEventAdapter.keyIsDown($0) })
}
