import Foundation

/// A normalized number may be valid in the schema's decimal representation
/// yet unrepresentable by the planner's finite, positive Double arithmetic.
public enum ConfigurationFreeModeMotionProjectionError: Error, Equatable, Sendable {
    case malformed
}

/// Detached motion values projected only from compiler-accepted configuration.
/// This value neither applies configuration nor creates a running motion loop.
public struct FreeModeMotionInput: Equatable, Sendable {
    public let baseLogicalUnitsPerSecond: Double
    public let easeInMilliseconds: Int

    fileprivate init(baseLogicalUnitsPerSecond: Double, easeInMilliseconds: Int) {
        self.baseLogicalUnitsPerSecond = baseLogicalUnitsPerSecond
        self.easeInMilliseconds = easeInMilliseconds
    }

    /// The existing policy owns validation of the explicit engineering inputs.
    public func motionPolicy(
        slowMultiplier: Double,
        maximumElapsedSeconds: Double
    ) -> FreeModeMotionPolicy? {
        FreeModeMotionPolicy(
            baseLogicalUnitsPerSecond: baseLogicalUnitsPerSecond,
            easeInMilliseconds: Double(easeInMilliseconds),
            slowMultiplier: slowMultiplier,
            maximumElapsedSeconds: maximumElapsedSeconds
        )
    }
}

public extension NormalizedConfiguration {
    /// Decodes only the motion fields, preserving canonical bytes and rejecting
    /// invalid or underflowed arithmetic without clamping or default fallback.
    func freeModeMotionInput() -> Result<FreeModeMotionInput, ConfigurationFreeModeMotionProjectionError> {
        do {
            let value = try JSONDecoder().decode(
                ConfigurationFreeModeMotionRoot.self,
                from: canonicalJSON()
            ).freeMode
            guard value.baseLogicalUnitsPerSecond.isFinite,
                  value.baseLogicalUnitsPerSecond > 0,
                  value.baseLogicalUnitsPerSecond <= 10_000,
                  (0...2000).contains(value.easeInMilliseconds)
            else { return .failure(.malformed) }
            return .success(FreeModeMotionInput(
                baseLogicalUnitsPerSecond: value.baseLogicalUnitsPerSecond,
                easeInMilliseconds: value.easeInMilliseconds
            ))
        } catch {
            return .failure(.malformed)
        }
    }

    /// Atomically projects motion and scroll from this one normalized
    /// configuration. Every engineering dependency remains caller-owned;
    /// failure in either policy or runtime construction returns no value.
    func runtimeFreeModeMotionConfiguration(
        slowMultiplier: Double,
        motionMaximumElapsedSeconds: Double,
        scrollMaximumElapsedSeconds: Double,
        tickNanoseconds: UInt64,
        pointerLocation: (@Sendable () throws -> DesktopPoint?)?,
        schedule: RuntimeFreeModeMotionConfiguration.Schedule?,
        pixelMapping: FreeModeScrollPixelMapping,
        allowsContinuousPixelScroll: Bool = true,
        wholePointTargets: Bool = false
    ) -> RuntimeFreeModeMotionConfiguration? {
        guard case .success(let motionInput) = freeModeMotionInput(),
              case .success(let scrollInput) = freeModeScrollInput(),
              let motionPolicy = motionInput.motionPolicy(
                slowMultiplier: slowMultiplier,
                maximumElapsedSeconds: motionMaximumElapsedSeconds
              ),
              let scrollConfiguration = scrollInput.runtimeScrollConfiguration(
                maximumElapsedSeconds: scrollMaximumElapsedSeconds,
                pixelMapping: pixelMapping,
                allowsContinuousPixelScroll: allowsContinuousPixelScroll
              )
        else { return nil }
        return RuntimeFreeModeMotionConfiguration(
            policy: motionPolicy,
            tickNanoseconds: tickNanoseconds,
            pointerLocation: pointerLocation,
            schedule: schedule,
            scrollConfiguration: scrollConfiguration,
            wholePointTargets: wholePointTargets
        )
    }
}

private struct ConfigurationFreeModeMotionRoot: Decodable {
    let freeMode: Motion

    struct Motion: Decodable {
        let baseLogicalUnitsPerSecond: Double
        let easeInMilliseconds: Int
    }
}
