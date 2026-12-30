import Testing
@testable import ArpinoCore

/// The steps of Free Mode that a held key makes.
enum FreeModeStepKind: CaseIterable, Sendable {
    /// The pointer moves.
    case move
    /// The lines that a scroll key scrolls when it goes down.
    case lines
    /// The smooth scroll after that.
    case pixels

    var key: String { self == .move ? "D" : "Comma" }

    func fits(_ event: FakePointer.Event) -> Bool {
        switch event.primitive {
        case .move: self == .move
        case .lineScroll: self == .lines
        case .scroll: self == .pixels
        case .buttonDown, .buttonUp: false
        }
    }
}

/// The moments of a step, in order.
enum FreeModeStepMoment: CaseIterable, Sendable {
    /// macOS is asked where the pointer is.
    case pointerRead
    /// The kernel has the event, and its last check is still to come.
    case waiting
    /// Everybody has agreed, and macOS gets the event now.
    case checked
    /// macOS has the event, and the kernel has not ended the step yet.
    case arrived

    var isAfterLastCheck: Bool { self == .checked || self == .arrived }
}

extension RuntimeStage {
    /// Makes one step with the key that belongs to it. The action runs once, at this moment of the step.
    func make(
        _ step: FreeModeStepKind, at moment: FreeModeStepMoment = .waiting,
        sourceLocation: SourceLocation = #_sourceLocation, _ action: @escaping @Sendable () -> Void = {}
    ) {
        // The lines of a scroll key come first and are a step of their own.
        if step != .lines { press(step.key) }
        switch moment {
        case .pointerRead: beforePointerRead.once(sourceLocation: sourceLocation, action)
        case .waiting: pointer.once(.preparing, sourceLocation: sourceLocation, action)
        case .checked: pointer.once(.checked, sourceLocation: sourceLocation, action)
        case .arrived: pointer.beforeFinish.once(sourceLocation: sourceLocation, action)
        }
        if step == .lines { press(step.key) } else { advance(by: .milliseconds(10)) }
    }

    /// How many steps of this kind have arrived.
    func count(of step: FreeModeStepKind) -> Int { pointer.events.filter(step.fits).count }

    /// The runtime asks for no event because of this action. In the middle of a step, the events themselves cannot show
    /// that: the kernel makes them on its own queue, a moment later.
    func expectNoRequest(sourceLocation: SourceLocation = #_sourceLocation, _ action: () -> Void) {
        let before = runtime.requestCount
        action()
        #expect(runtime.requestCount == before, sourceLocation: sourceLocation)
    }
}
