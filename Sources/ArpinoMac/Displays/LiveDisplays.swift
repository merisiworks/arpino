import AppKit
import ArpinoCore

/// The displays as they are now, and a number that grows with each change.
@MainActor
public final class LiveDisplays {
    private let catalog: LiveDisplayCatalog
    private let center: NotificationCenter
    private var latest = DisplaySnapshot(generation: 0, displays: [])
    /// The number that `observe` told last.
    private var toldGeneration: UInt64 = 0

    public convenience init() { self.init(catalog: LiveDisplayCatalog(), center: .default) }

    init(catalog: LiveDisplayCatalog, center: NotificationCenter) {
        self.catalog = catalog
        self.center = center
    }

    public var snapshot: DisplaySnapshot {
        latest = catalog.snapshot(after: latest)
        return latest
    }

    /// Calls `changed` after each change.
    ///
    /// macOS also reports when only the Dock has another size. The displays are the same then, so an open mode stays
    /// open.
    public func observe(_ changed: @escaping @MainActor @Sendable () -> Void) {
        toldGeneration = snapshot.generation
        // This object lives as long as the app, so nothing ends the observation.
        _ = center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.snapshot.generation != self.toldGeneration else { return }
                self.toldGeneration = self.latest.generation
                changed()
            }
        }
    }
}
