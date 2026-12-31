public struct PracticeClock: Equatable, Sendable {
    public private(set) var elapsedNanoseconds: UInt64 = 0
    public private(set) var isRunning: Bool = false
    public private(set) var isValid: Bool = true

    private enum State: Equatable, Sendable {
        case fresh
        case running
        case paused
        case stopped
        case invalid
    }

    private var state: State = .fresh
    private var lastAcceptedTimestamp: UInt64?

    public init() {}

    @discardableResult
    public mutating func start(at timestamp: UInt64) -> Bool {
        guard state == .fresh else { return false }

        self.lastAcceptedTimestamp = timestamp
        state = .running
        isRunning = true
        return true
    }

    public mutating func advance(to timestamp: UInt64) {
        switch state {
        case .running:
            _ = acceptActiveTimestamp(timestamp)
        case .paused:
            _ = acceptPausedTimestamp(timestamp)
        case .fresh, .stopped, .invalid:
            break
        }
    }

    @discardableResult
    public mutating func pause(at timestamp: UInt64) -> Bool {
        guard state == .running else { return false }
        guard acceptActiveTimestamp(timestamp) else { return false }

        state = .paused
        isRunning = false
        return true
    }

    @discardableResult
    public mutating func resume(at timestamp: UInt64) -> Bool {
        guard state == .paused else { return false }
        guard acceptPausedTimestamp(timestamp) else { return false }

        state = .running
        isRunning = true
        return true
    }

    @discardableResult
    public mutating func stop(at timestamp: UInt64) -> Bool {
        switch state {
        case .running:
            guard acceptActiveTimestamp(timestamp) else { return false }
        case .paused:
            guard acceptPausedTimestamp(timestamp) else { return false }
        case .fresh, .stopped, .invalid:
            return false
        }

        state = .stopped
        isRunning = false
        return true
    }

    private mutating func acceptActiveTimestamp(_ timestamp: UInt64) -> Bool {
        guard let lastAcceptedTimestamp, timestamp >= lastAcceptedTimestamp else {
            invalidate()
            return false
        }

        let interval = timestamp - lastAcceptedTimestamp
        let (updatedElapsedNanoseconds, overflow) = elapsedNanoseconds.addingReportingOverflow(interval)
        guard !overflow else {
            invalidate()
            return false
        }

        elapsedNanoseconds = updatedElapsedNanoseconds
        self.lastAcceptedTimestamp = timestamp
        return true
    }

    private mutating func acceptPausedTimestamp(_ timestamp: UInt64) -> Bool {
        guard let lastAcceptedTimestamp, timestamp >= lastAcceptedTimestamp else {
            invalidate()
            return false
        }

        self.lastAcceptedTimestamp = timestamp
        return true
    }

    private mutating func invalidate() {
        state = .invalid
        isRunning = false
        isValid = false
    }
}
