import ApplicationServices
import ArpinoCore
import Foundation

/// What an app says about the name of a control, for the search in Quick Mode.
enum ControlName: Equatable {
    case name(String)
    case unnamed
    /// Secure input is active, for example in a password field. Then no name of any control may be read.
    case protected

    /// Reads a name, but never while secure input is active.
    ///
    /// The read is a message to another app, and secure input can begin while it is on its way. So the question about
    /// secure input comes before each step. What arrives after its begin is not even converted to text.
    ///
    /// - Parameter strings: The title and the description, if there are any. The first one with a text is the name.
    /// - Returns: Nil if the name is not known.
    static func read<Raw>(
        secureInputIsActive: () -> Bool, copy: () -> Raw?, strings: (Raw) -> [String]
    ) -> Self? {
        guard !secureInputIsActive() else { return .protected }
        let raw = copy()
        guard !secureInputIsActive() else { return .protected }
        guard let raw else { return nil }
        let texts = strings(raw)
        guard !secureInputIsActive() else { return .protected }
#if DEBUG
        QuickModeSearch.nameUseObserver?()
#endif
        let name = texts.lazy.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        guard let name else { return .unnamed }
        // A longer name counts as a name that the app has not told. If Arpino cut it, the search would miss what stands
        // behind the cut, and a change there would go unnoticed before the click.
        return name.utf16.count <= QuickModeSearch.maximumNameLength ? .name(name) : nil
    }
}

extension AppQuestions {
    /// Nil if the app gives no answer in time, or if the name is too long.
    func name(of control: FoundControl) -> ControlName? {
        guard QuickModeSearch.namedRoles.contains(control.kind) else { return .unnamed }
        return ask(control.element) { reads.name(of: $0, role: control.facts.role) }
    }
}
