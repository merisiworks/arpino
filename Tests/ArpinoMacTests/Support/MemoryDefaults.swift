import Foundation

/// Preferences in memory. A test never writes into the home folder of the person who runs it.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private let values = Locked<[String: Any]>([:])

    init() { super.init(suiteName: nil)! }

    override func object(forKey name: String) -> Any? { values.value[name] }
    override func set(_ value: Any?, forKey name: String) { values.update { $0[name] = value } }
    override func bool(forKey name: String) -> Bool { object(forKey: name) as? Bool ?? false }
    override func set(_ value: Bool, forKey name: String) { set(value as Any?, forKey: name) }
}
