import Foundation

/// Purely composes the seventeen validated held Free Mode keys onto an
/// accepted normalized source. Every other field, including Free Mode
/// behavior, in-overlay actions and the drag key, must remain byte-identical;
/// persistence and application belong to the callers.
public enum FreeModeKeyBindingsConfigurationCandidateComposer {
    public typealias Result = BehaviorConfigurationCandidateComposer.Result

    /// The compiler rechecks `keys` against the source's own in-overlay
    /// actions and drag key, so a map validated against other actions is
    /// refused here rather than adopted.
    public static func compose(
        source: NormalizedConfiguration,
        keys: FreeModeKeyBindings,
        preparedMacOSDefault: ConfigurationCompiler.PreparedMacOSDefault
    ) -> Result {
        guard case .success(let sourceKeys) = source.freeModeKeyBindings() else {
            return .rejected(.sourceBehaviorProjectionFailed)
        }
        guard var parser = ConfigurationJSONParser(data: source.canonicalJSON()),
              case .object(var root) = parser.parseDocument(),
              case .object(var freeMode) = root["freeMode"]
        else { return .rejected(.behaviorEncodingFailed) }
        // Leaves are listed in role order. An unchanged key keeps the
        // source's exact accepted value.
        for (role, (_, leaf)) in zip(FreeModeKeyBindings.Role.allCases, FreeModeKeyBindings.configurationLeaves)
        where keys.physicalKey(for: role) != sourceKeys.physicalKey(for: role) {
            freeMode[leaf] = .string(keys.physicalKey(for: role))
        }
        root["freeMode"] = .object(freeMode)

        let compilation = ConfigurationCompiler.compile(
            document: ConfigurationDocument(data: ConfigurationJSONValue.object(root).canonicalJSON),
            preparedMacOSDefault: preparedMacOSDefault
        )
        guard let candidate = compilation.normalizedConfiguration else {
            return .rejected(.compiler(compilation.diagnostics))
        }
        guard case .success(let projected) = candidate.freeModeKeyBindings(), projected == keys else {
            return .rejected(.behaviorProjectionFailed)
        }
        guard candidate.isFreeModeKeysOnly(comparedTo: source) else {
            return .rejected(.unsupportedChange)
        }
        return .accepted(candidate)
    }
}
