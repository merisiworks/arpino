public enum PracticeGuidedOutcome: Sendable, Equatable {
    case completed
    case skipped
    case interrupted
    case aborted
}

public struct PracticeBestKey: Sendable, Equatable, Hashable {
    public let lessonID: PracticeLessonID
    public let scoringVersion: Int

    public init(lessonID: PracticeLessonID, scoringVersion: Int) {
        self.lessonID = lessonID
        self.scoringVersion = scoringVersion
    }
}

/// Coarse in-memory progress suitable for later persistence by a separate store.
public struct PracticeProgress: Sendable, Equatable {
    public let completedLessonIDs: Set<PracticeLessonID>
    public let bestRecords: [PracticeBestKey: PracticeBestRecord]

    public init(
        completedLessonIDs: Set<PracticeLessonID> = [],
        bestRecords: [PracticeBestKey: PracticeBestRecord] = [:]
    ) {
        self.completedLessonIDs = completedLessonIDs
        self.bestRecords = bestRecords
    }

    init?(
        restoring completedLessonIDs: Set<PracticeLessonID>,
        bestRecords: [PracticeBestKey: PracticeBestRecord]
    ) {
        guard bestRecords.allSatisfy({ entry in
            let key = entry.key
            let record = entry.value
            return key.scoringVersion == record.scoringVersion
                && completedLessonIDs.contains(key.lessonID)
                && PracticeLesson.descriptor(for: key.lessonID)?.isChallengeEligible == true
        }) else {
            return nil
        }
        self.init(completedLessonIDs: completedLessonIDs, bestRecords: bestRecords)
    }

    public var recommendedLessonID: PracticeLessonID? {
        recommendedLessonID(modalLessonAvailable: false)
    }

    public func recommendedLessonID(modalLessonAvailable: Bool) -> PracticeLessonID? {
        PracticeLesson.catalog.first { lesson in
            guard lesson.id != .modalPreviewConfirm || modalLessonAvailable else { return false }
            return !completedLessonIDs.contains(lesson.id)
                && lesson.prerequisites.isSubset(of: completedLessonIDs)
        }?.id
    }

    public func recordingGuidedOutcome(_ outcome: PracticeGuidedOutcome, for lessonID: PracticeLessonID) -> PracticeProgress {
        guard outcome == .completed else { return self }
        return recordingGuidedCompletion(lessonID)
    }

    public func recordingGuidedCompletion(_ lessonID: PracticeLessonID) -> PracticeProgress {
        guard PracticeLesson.descriptor(for: lessonID) != nil else { return self }
        var next = completedLessonIDs
        next.insert(lessonID)
        return PracticeProgress(completedLessonIDs: next, bestRecords: bestRecords)
    }

    public func isChallengeUnlocked(for lessonID: PracticeLessonID) -> Bool {
        guard let lesson = PracticeLesson.descriptor(for: lessonID), lesson.isChallengeEligible else { return false }
        return completedLessonIDs.contains(lessonID)
    }

    public func best(for lessonID: PracticeLessonID, scoringVersion: Int) -> PracticeBestRecord? {
        bestRecords[PracticeBestKey(lessonID: lessonID, scoringVersion: scoringVersion)]
    }

    public func recordingChallengeCompletion(
        _ completion: PracticeChallengeCompletion,
        for lessonID: PracticeLessonID,
        scoringVersion: Int
    ) -> PracticeProgress {
        guard scoringVersion >= 0,
              isChallengeUnlocked(for: lessonID),
              case let .completed(result) = completion,
              let lesson = PracticeLesson.descriptor(for: lessonID),
              result.score.correctCount == lesson.challengeTargetCount
        else { return self }

        let key = PracticeBestKey(lessonID: lessonID, scoringVersion: scoringVersion)
        let candidate = PracticeBestRecord(result: result, scoringVersion: scoringVersion)
        guard let existing = bestRecords[key] else {
            var next = bestRecords
            next[key] = candidate
            return PracticeProgress(completedLessonIDs: completedLessonIDs, bestRecords: next)
        }
        guard existing.isBeaten(by: result) else { return self }
        var next = bestRecords
        next[key] = candidate
        return PracticeProgress(completedLessonIDs: completedLessonIDs, bestRecords: next)
    }
}
