import AppKit
import ArpinoCore
import CoreGraphics

/// Reads the ID of a display from the number that AppKit gives for a screen.
enum NativeDisplayIDParser {
    /// Nil unless the number is a whole number that can be the ID of a display.
    static func parse(_ number: NSNumber?) -> CGDirectDisplayID? {
        guard let number, let displayID = CGDirectDisplayID(exactly: number.doubleValue),
              displayID != kCGNullDirectDisplay
        else { return nil }
        return displayID
    }
}

/// Describes the displays from what Core Graphics and AppKit say about them.
///
/// The displays can change while they are read. So everything is read twice, and a snapshot has displays only when both
/// readings are equal, each display has exactly one screen, and every value makes sense. Otherwise the snapshot is
/// empty and nothing opens: a guess could send a click to the wrong place.
@MainActor
struct LiveDisplayCatalog {
    /// What AppKit says about a display.
    struct Screen: Equatable {
        /// Nil when AppKit gives no usable number for it.
        let displayID: CGDirectDisplayID?
        let frame: CGRect
        let scaleFactor: Double
        /// What the camera housing hides, from the upper left corner of this screen. Nil without one.
        var cameraHousing: CGRect?

        /// AppKit does not tell the place of the housing, but the free areas beside it, which are as high as it is.
        static func housing(between left: CGRect?, and right: CGRect?, onScreenOfWidth width: CGFloat) -> CGRect? {
            guard let left, let right, !left.isEmpty, !right.isEmpty, left.width + right.width < width
            else { return nil }
            return CGRect(x: left.width, y: 0, width: width - left.width - right.width, height: left.height)
        }
    }

    /// What Core Graphics says about a display.
    struct Display: Equatable {
        let bounds: CGRect
        let isInMirrorSet: Bool
        /// The display whose picture this one shows, if it is not its own.
        let mirrorsDisplayID: CGDirectDisplayID?
    }

    /// How the catalog reads from macOS.
    struct NativeReads {
        var listActiveDisplays: @MainActor (
            UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?
        ) -> CGError = CGGetActiveDisplayList
        var screens: @MainActor () -> [Screen] = {
            NSScreen.screens.map { screen in
                Screen(displayID: NativeDisplayIDParser.parse(
                           screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber),
                       frame: screen.frame,
                       scaleFactor: Double(screen.backingScaleFactor),
                       cameraHousing: Screen.housing(
                           between: screen.auxiliaryTopLeftArea, and: screen.auxiliaryTopRightArea,
                           onScreenOfWidth: screen.frame.width))
            }
        }
        var display: @MainActor (CGDirectDisplayID) -> Display = { displayID in
            let bounds = CGDisplayBounds(displayID)
            let isInMirrorSet = CGDisplayIsInMirrorSet(displayID) != 0
            let mirrored = CGDisplayMirrorsDisplay(displayID)
            return Display(bounds: bounds, isInMirrorSet: isInMirrorSet,
                           mirrorsDisplayID: mirrored == kCGNullDirectDisplay ? nil : mirrored)
        }
    }

    /// All displays at one moment.
    private struct Reading: Equatable {
        let mainDisplayID: CGDirectDisplayID
        let screens: [CGDirectDisplayID: Screen]
        let displays: [CGDirectDisplayID: Display]
    }

    var nativeReads = NativeReads()

    /// The displays now. If nothing has changed since the last snapshot, they keep its number, and otherwise they get
    /// the next one.
    func snapshot(after last: DisplaySnapshot) -> DisplaySnapshot {
        let now = displays()
        func snapshot(_ generation: UInt64) -> DisplaySnapshot {
            DisplaySnapshot(generation: generation, displays: now?.all ?? [], mainDisplayID: now?.mainID)
        }
        return snapshot(last.generation) == last ? last : snapshot(last.generation + 1)
    }

    private func displays() -> (all: [DisplayDescriptor], mainID: CGDirectDisplayID)? {
        guard let reading = read(), let displays = Self.descriptors(of: reading), read() == reading else { return nil }
        return (displays, reading.mainDisplayID)
    }

    /// Nil unless each active display has exactly one screen.
    private func read() -> Reading? {
        guard let displayIDs = activeDisplayIDs() else { return nil }
        let screenList = nativeReads.screens()
        let displays = displayIDs.map(nativeReads.display)
        var screens: [CGDirectDisplayID: Screen] = [:]
        for screen in screenList {
            guard let displayID = screen.displayID, screens.updateValue(screen, forKey: displayID) == nil
            else { return nil }
        }
        guard screens.count == displayIDs.count, Set(screens.keys) == Set(displayIDs) else { return nil }
        return Reading(mainDisplayID: displayIDs[0], screens: screens,
                       displays: Dictionary(uniqueKeysWithValues: zip(displayIDs, displays)))
    }

    /// The main display, which has the menu bar, comes first. Nil when macOS gives no list, or when the list grows or
    /// shrinks while it is read.
    private func activeDisplayIDs() -> [CGDirectDisplayID]? {
        var count: UInt32 = 0
        guard nativeReads.listActiveDisplays(0, nil, &count) == .success, count > 0 else { return nil }
        // One place more than needed shows a display that has just been added.
        let capacity = count + 1
        var displayIDs = [CGDirectDisplayID](repeating: kCGNullDirectDisplay, count: Int(capacity))
        var listedCount: UInt32 = 0
        guard nativeReads.listActiveDisplays(capacity, &displayIDs, &listedCount) == .success,
              listedCount == count
        else { return nil }
        return Array(displayIDs.prefix(Int(count)))
    }

    /// Nil when one of the displays makes no sense.
    private static func descriptors(of reading: Reading) -> [DisplayDescriptor]? {
        var descriptors: [DisplayDescriptor] = []
        for (displayID, display) in reading.displays {
            guard let screen = reading.screens[displayID], mirroringMakesSense(display, among: reading.displays)
            else { return nil }
            let descriptor = DisplayDescriptor(
                id: displayID, frame: desktopRect(display.bounds), screenFrame: desktopRect(screen.frame),
                scaleFactor: screen.scaleFactor,
                // Displays that show the same picture form a group. It has the ID of the display whose picture they
                // show.
                mirrorGroupID: display.isInMirrorSet ? UInt64(display.mirrorsDisplayID ?? displayID) : nil,
                cameraHousing: screen.cameraHousing.map {
                    desktopRect($0.offsetBy(dx: display.bounds.minX, dy: display.bounds.minY))
                })
            guard descriptor.isValid else { return nil }
            descriptors.append(descriptor)
        }
        return descriptors
    }

    /// A display has its own picture, or it shows the picture of another active display that has its own.
    private static func mirroringMakesSense(_ display: Display,
                                            among displays: [CGDirectDisplayID: Display]) -> Bool {
        guard let mirroredID = display.mirrorsDisplayID else { return true }
        guard display.isInMirrorSet, let mirrored = displays[mirroredID] else { return false }
        return mirrored.isInMirrorSet && mirrored.mirrorsDisplayID == nil
    }

    private static func desktopRect(_ rect: CGRect) -> DesktopRect {
        DesktopRect(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }
}
