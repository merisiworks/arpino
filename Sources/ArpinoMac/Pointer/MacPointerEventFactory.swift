import CoreGraphics
import ArpinoCore

/// The events of macOS for one pointer button.
struct MacPointerButtonEvents {
    let down: CGEventType
    let up: CGEventType
    let dragged: CGEventType
    /// Only the first two buttons have events of their own. The others share theirs, and this number tells them apart.
    /// Browsers take 3 and 4 as Back and Forward.
    let number: Int64

    init(_ button: PointerButton) {
        (down, up, dragged) = switch button {
        case .primary: (.leftMouseDown, .leftMouseUp, .leftMouseDragged)
        case .secondary: (.rightMouseDown, .rightMouseUp, .rightMouseDragged)
        case .middle, .back, .forward: (.otherMouseDown, .otherMouseUp, .otherMouseDragged)
        }
        number = switch button {
        case .primary: 0
        case .secondary: 1
        case .middle: 2
        case .back: 3
        case .forward: 4
        }
    }
}

/// Builds the pointer events that Arpino posts.
enum MacPointerEventFactory {
    /// For a step of a click, a move or a scroll. `clickState` counts the clicks of a double or a triple click.
    static func event(_ primitive: PointerEffectPrimitive, at location: DesktopPoint,
                      clickState: Int64 = 1, modifiers: Set<KeyModifier> = []) -> CGEvent? {
        guard location.isFinite else { return nil }
        let event: CGEvent? = switch primitive {
        case .move:
            mouseEvent(.mouseMoved, at: location, clickState: 0)
        case .buttonDown(let button):
            buttonEvent(button, isDown: true, at: location, clickState: clickState)
        case .buttonUp(let button):
            buttonEvent(button, isDown: false, at: location, clickState: clickState)
        case .scroll(let delta):
            scrollEvent(.pixel, vertical: delta.vertical, horizontal: delta.horizontal, at: location)
        case .lineScroll(let delta):
            scrollEvent(.line, vertical: delta.vertical, horizontal: delta.horizontal, at: location)
        }
        if let event { complete(event, modifiers) }
        return event
    }

    /// For a step of a drag. `clickState` is the number of its click, or 0 for a release that ends no click. A move
    /// needs the point from which the drag comes.
    static func event(_ primitive: PointerDragPrimitive, button: PointerButton, clickState: Int64,
                      modifiers: Set<KeyModifier> = [], at location: DesktopPoint, from origin: DesktopPoint? = nil
    ) -> CGEvent? {
        guard location.isFinite else { return nil }
        let event: CGEvent?
        switch primitive {
        case .buttonDown:
            event = buttonEvent(button, isDown: true, at: location, clickState: clickState)
        case .buttonUp:
            event = buttonEvent(button, isDown: false, at: location, clickState: clickState)
        case .move:
            guard let origin,
                  let deltaX = wholePointDelta(from: origin.x, to: location.x),
                  let deltaY = wholePointDelta(from: origin.y, to: location.y) else { return nil }
            let native = MacPointerButtonEvents(button)
            event = mouseEvent(native.dragged, button: native.number, at: location, clickState: clickState)
            // Apps read the movement from these fields. macOS fills them in only for a real mouse.
            event?.setIntegerValueField(.mouseEventDeltaX, value: deltaX)
            event?.setIntegerValueField(.mouseEventDeltaY, value: deltaY)
        }
        if let event { complete(event, modifiers) }
        return event
    }

    /// For a marker behind an event.
    static func event(_ marker: MacPointerArrivals.Marker, number: Int64) -> CGEvent? {
        guard marker.point.isFinite else { return nil }
        let button = marker.button.map { MacPointerButtonEvents($0).number }
        let event = mouseEvent(marker.type, button: button ?? 0, at: marker.point, clickState: marker.clickState)
        if let event {
            setNumber(number, of: event)
            complete(event, marker.modifiers)
        }
        return event
    }

    /// `MacEventListener` knows a move by this number. Apps do not look at it.
    static func setNumber(_ number: Int64, of event: CGEvent) {
        event.setIntegerValueField(.mouseEventNumber, value: number)
    }

    private static func buttonEvent(_ button: PointerButton, isDown: Bool, at location: DesktopPoint,
                                    clickState: Int64) -> CGEvent? {
        let native = MacPointerButtonEvents(button)
        return mouseEvent(isDown ? native.down : native.up, button: native.number, at: location,
                          clickState: clickState)
    }

    private static func mouseEvent(_ type: CGEventType, button: Int64 = 0, at location: DesktopPoint,
                                   clickState: Int64) -> CGEvent? {
        guard let nativeButton = CGMouseButton(rawValue: UInt32(button)),
              let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: CGPoint(x: location.x, y: location.y),
                                  mouseButton: nativeButton) else { return nil }
        event.setIntegerValueField(.mouseEventButtonNumber, value: button)
        event.setIntegerValueField(.mouseEventClickState, value: clickState)
        return event
    }

    private static func scrollEvent(_ units: CGScrollEventUnit, vertical: Int32, horizontal: Int32,
                                    at location: DesktopPoint) -> CGEvent? {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                            wheel1: vertical, wheel2: horizontal, wheel3: 0)
        event?.location = CGPoint(x: location.x, y: location.y)
        return event
    }

    /// Sets the flags of the action, and says that the event is from Arpino. Before that the event has the flags of
    /// every key that is held, of Caps Lock, and what the last posted event has left.
    private static func complete(_ event: CGEvent, _ modifiers: Set<KeyModifier>) {
        event.flags = modifiers.reduce(.maskNonCoalesced) { $0.union($1.eventFlag) }
        event.setIntegerValueField(.eventSourceUserData,
                                   value: Int64(bitPattern: MacEventIdentity.sourceMarker))
    }
}

private extension KeyModifier {
    var eventFlag: CGEventFlags {
        switch self {
        case .control: .maskControl
        case .option: .maskAlternate
        case .shift: .maskShift
        case .command: .maskCommand
        }
    }
}

/// The distance in whole points, so that the distances of many moves add up to the whole way. Nil if it does not fit.
private func wholePointDelta(from origin: Double, to target: Double) -> Int64? {
    let delta = target.rounded() - origin.rounded()
    guard delta.isFinite else { return nil }
    return Int64(exactly: delta)
}
