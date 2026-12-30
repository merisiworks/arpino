/// A job that a person can give to any key.
public protocol KeyJob: Hashable, CaseIterable, Sendable {
    /// Where the settings file has the key of this job.
    var settingsPlace: SettingsPlace { get }
}

/// One key for each job, and one job for each key. The check of the settings file makes sure of the second part.
public struct KeyAssignments<Job: KeyJob>: Equatable, Sendable {
    private let keys: [Job: String]
    /// The other way round, because every key press asks for it.
    private let jobs: [String: Job]

    init(_ key: (Job) throws -> String) rethrows {
        keys = try Dictionary(uniqueKeysWithValues: Job.allCases.map { ($0, try key($0)) })
        jobs = Dictionary(uniqueKeysWithValues: keys.map { ($1, $0) })
    }

    /// The initializer asks for the key of every job, so there is one.
    public subscript(job: Job) -> String { keys[job]! }

    /// What this key does. Nil if it has none of these jobs.
    public func job(of key: String) -> Job? { jobs[key] }

    /// The key of this job, as Arpino calls it on screen.
    public func name(of job: Job) -> String { KeyLegends.name(of: self[job]) }

    var all: Set<String> { Set(keys.values) }
}
