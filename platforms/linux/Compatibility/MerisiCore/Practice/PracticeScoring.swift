public enum PracticeResolvedAttempt: Sendable, Equatable {
    case correct
    case wrong
}

/// Aggregate-only scoring state. It deliberately contains no target, input, or timing trace.
public struct PracticeScoreSnapshot: Sendable, Equatable, Hashable {
    public static let maximumResolvedAttempts = 10_000

    public let correctCount: Int
    public let wrongCount: Int
    public let currentStreak: Int
    public let bestStreak: Int

    public init() {
        correctCount = 0
        wrongCount = 0
        currentStreak = 0
        bestStreak = 0
    }

    private init(correctCount: Int, wrongCount: Int, currentStreak: Int, bestStreak: Int) {
        self.correctCount = correctCount
        self.wrongCount = wrongCount
        self.currentStreak = currentStreak
        self.bestStreak = bestStreak
    }

    public var resolvedAttemptCount: Int { correctCount + wrongCount }

    /// Returns nil when the bounded aggregate cannot accept another resolved attempt.
    public func recording(_ attempt: PracticeResolvedAttempt) -> PracticeScoreSnapshot? {
        guard resolvedAttemptCount < Self.maximumResolvedAttempts else { return nil }
        switch attempt {
        case .correct:
            let nextStreak = currentStreak + 1
            return PracticeScoreSnapshot(
                correctCount: correctCount + 1,
                wrongCount: wrongCount,
                currentStreak: nextStreak,
                bestStreak: max(bestStreak, nextStreak)
            )
        case .wrong:
            return PracticeScoreSnapshot(
                correctCount: correctCount,
                wrongCount: wrongCount + 1,
                currentStreak: 0,
                bestStreak: bestStreak
            )
        }
    }
}

public struct PracticeChallengeResult: Sendable, Equatable, Hashable {
    public let score: PracticeScoreSnapshot
    public let elapsedNanoseconds: UInt64

    private init(score: PracticeScoreSnapshot, elapsedNanoseconds: UInt64) {
        self.score = score
        self.elapsedNanoseconds = elapsedNanoseconds
    }

    /// Makes a normal completion only from a non-empty aggregate score.
    public static func completed(score: PracticeScoreSnapshot, elapsedNanoseconds: UInt64) -> PracticeChallengeResult? {
        guard score.resolvedAttemptCount > 0 else { return nil }
        return PracticeChallengeResult(score: score, elapsedNanoseconds: elapsedNanoseconds)
    }

    public func isBetter(than other: PracticeChallengeResult) -> Bool {
        PracticeScoreOrdering.isBetter(
            correctCount: score.correctCount,
            resolvedAttemptCount: score.resolvedAttemptCount,
            elapsedNanoseconds: elapsedNanoseconds,
            thanCorrectCount: other.score.correctCount,
            thanResolvedAttemptCount: other.score.resolvedAttemptCount,
            thanElapsedNanoseconds: other.elapsedNanoseconds
        )
    }
}

enum PracticeScoreOrdering {
    static func isBetter(
        correctCount: Int,
        resolvedAttemptCount: Int,
        elapsedNanoseconds: UInt64,
        thanCorrectCount: Int,
        thanResolvedAttemptCount: Int,
        thanElapsedNanoseconds: UInt64
    ) -> Bool {
        let lhs = correctCount.multipliedReportingOverflow(by: thanResolvedAttemptCount)
        let rhs = thanCorrectCount.multipliedReportingOverflow(by: resolvedAttemptCount)
        guard !lhs.overflow, !rhs.overflow else { return false }
        if lhs.partialValue != rhs.partialValue { return lhs.partialValue > rhs.partialValue }
        return elapsedNanoseconds < thanElapsedNanoseconds
    }
}

/// Terminal result types make best-score eligibility explicit at the call site.
public enum PracticeChallengeCompletion: Sendable, Equatable, Hashable {
    case completed(PracticeChallengeResult)
    case interrupted
    case aborted
}

public struct PracticeBestRecord: Sendable, Equatable, Hashable {
    public let correctCount: Int
    public let resolvedAttemptCount: Int
    public let bestStreak: Int
    public let elapsedNanoseconds: UInt64
    public let scoringVersion: Int

    init(result: PracticeChallengeResult, scoringVersion: Int) {
        correctCount = result.score.correctCount
        resolvedAttemptCount = result.score.resolvedAttemptCount
        bestStreak = result.score.bestStreak
        elapsedNanoseconds = result.elapsedNanoseconds
        self.scoringVersion = scoringVersion
    }

    init?(
        validatedCorrectCount correctCount: Int,
        resolvedAttemptCount: Int,
        bestStreak: Int,
        elapsedNanoseconds: UInt64,
        scoringVersion: Int
    ) {
        guard scoringVersion >= 0,
              correctCount >= 1,
              resolvedAttemptCount >= correctCount,
              resolvedAttemptCount <= PracticeScoreSnapshot.maximumResolvedAttempts
        else {
            return nil
        }
        let wrongCount = resolvedAttemptCount - correctCount
        guard bestStreak >= resolvedAttemptCount / (wrongCount + 1),
              bestStreak <= correctCount
        else {
            return nil
        }
        self.correctCount = correctCount
        self.resolvedAttemptCount = resolvedAttemptCount
        self.bestStreak = bestStreak
        self.elapsedNanoseconds = elapsedNanoseconds
        self.scoringVersion = scoringVersion
    }

    func isBeaten(by result: PracticeChallengeResult) -> Bool {
        PracticeScoreOrdering.isBetter(
            correctCount: result.score.correctCount,
            resolvedAttemptCount: result.score.resolvedAttemptCount,
            elapsedNanoseconds: result.elapsedNanoseconds,
            thanCorrectCount: correctCount,
            thanResolvedAttemptCount: resolvedAttemptCount,
            thanElapsedNanoseconds: elapsedNanoseconds
        )
    }
}
