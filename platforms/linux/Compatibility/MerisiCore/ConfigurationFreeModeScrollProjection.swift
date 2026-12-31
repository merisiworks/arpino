import Foundation

/// A normalized scroll rate can be schema-valid as a decimal value while still
/// being unrepresentable by finite, positive planner arithmetic.
public enum ConfigurationFreeModeScrollProjectionError: Error, Equatable, Sendable {
    case malformed
}

/// Detached scroll values projected only from compiler-accepted configuration.
/// This value neither applies configuration nor creates a scrolling loop.
public struct FreeModeScrollInput: Equatable, Sendable {
    public let lineStep: Int
    public let continuousLogicalUnitsPerSecond: Double

    fileprivate init(lineStep: Int, continuousLogicalUnitsPerSecond: Double) {
        self.lineStep = lineStep
        self.continuousLogicalUnitsPerSecond = continuousLogicalUnitsPerSecond
    }

    /// The planner owns validation of the explicit engineering elapsed cap.
    public func scrollPolicy(
        maximumElapsedSeconds: Double
    ) -> FreeModeScrollPolicy? {
        FreeModeScrollPolicy(
            continuousLogicalUnitsPerSecond: continuousLogicalUnitsPerSecond,
            maximumElapsedSeconds: maximumElapsedSeconds
        )
    }

    /// Combines compiler-accepted scroll fields with the caller-owned runtime
    /// engineering policy. No mapping, elapsed cap, or native gesture default
    /// is inferred here.
    public func runtimeScrollConfiguration(
        maximumElapsedSeconds: Double,
        pixelMapping: FreeModeScrollPixelMapping,
        allowsContinuousPixelScroll: Bool = true
    ) -> RuntimeFreeModeScrollConfiguration? {
        guard let scrollPolicy = scrollPolicy(
            maximumElapsedSeconds: maximumElapsedSeconds
        ) else { return nil }
        return RuntimeFreeModeScrollConfiguration(
            lineStep: lineStep,
            scrollPolicy: scrollPolicy,
            pixelMapping: pixelMapping,
            allowsContinuousPixelScroll: allowsContinuousPixelScroll
        )
    }
}

public extension NormalizedConfiguration {
    /// Decodes only scroll fields, preserving canonical bytes and rejecting
    /// invalid or underflowed arithmetic without clamping or fallback.
    func freeModeScrollInput() -> Result<FreeModeScrollInput, ConfigurationFreeModeScrollProjectionError> {
        do {
            let value = try JSONDecoder().decode(
                ConfigurationFreeModeScrollRoot.self,
                from: canonicalJSON()
            ).scroll
            guard FreeModeLineScrollPolicy.accepts(step: value.lineStep),
                  value.continuousLogicalUnitsPerSecond.isFinite,
                  value.continuousLogicalUnitsPerSecond > 0,
                  value.continuousLogicalUnitsPerSecond <= 10_000
            else { return .failure(.malformed) }
            return .success(FreeModeScrollInput(
                lineStep: value.lineStep,
                continuousLogicalUnitsPerSecond: value.continuousLogicalUnitsPerSecond
            ))
        } catch {
            return .failure(.malformed)
        }
    }
}

private struct ConfigurationFreeModeScrollRoot: Decodable {
    let scroll: Scroll

    struct Scroll: Decodable {
        let lineStep: Int
        let continuousLogicalUnitsPerSecond: Double
    }
}
