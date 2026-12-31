import ArpinoWindowsLogic
import Foundation
import MerisiCore

public extension OverlayAppearanceBaseColorway {
    /// Same field mapping as the Mac editor's replacingBaseColorway.
    /// Keep unrelated sizing, transparency and motion choices intact.
    var linuxSettingsPatch: [String: String] {
        let standard = standardColors, high = highContrastColors
        return [
            "appearance.backdrop.tint": standard.backdrop,
            "appearance.backdrop.solidFallback": standard.backdrop,
            "appearance.grid.primaryStroke": standard.structure,
            "appearance.grid.mutedStroke": standard.structure,
            "appearance.grid.subgridStroke": standard.structure,
            "appearance.grid.selectedFill": standard.activeTarget,
            "appearance.text.primary": standard.labels,
            "appearance.text.secondary": standard.labels,
            "appearance.text.muted": standard.labels,
            "appearance.highContrast.backdropTint": high.backdrop,
            "appearance.highContrast.solidFallback": high.backdrop,
            "appearance.highContrast.primaryStroke": high.structure,
            "appearance.highContrast.mutedStroke": high.structure,
            "appearance.highContrast.selectedFill": high.activeTarget,
            "appearance.highContrast.primaryText": high.labels,
            "appearance.highContrast.secondaryText": high.labels,
            "appearance.highContrast.mutedText": high.labels
        ]
    }
}

public enum LinuxSettingsError: String, Error, Sendable {
    case unreadable = "Could not read the settings file. Check the file and its permissions."
    case invalid = "The current settings file is invalid. Repair it in the configuration folder before editing."
    case changed = "Settings changed elsewhere. Reopen Settings to load the latest file."
    case backup = "Could not back up your settings. Check the backups folder."
    case write = "Could not save your settings. Check folder permissions and free space."
    case unsupported = "This change is not supported."
    case conflict = "Check for conflicting shortcuts, reserved keys or values outside the allowed range."
    case duplicateTap = "Display and Quick Mode need different modifier keys, even for a double tap."
    case actions = "Choose unique action and drag keys that are free in the grid."
    case grid = "Use 16 different grid keys and keep action and navigation keys free."
    case opening = "Choose different opening shortcuts with supported keys and modifiers."
    case appearance = "Check the colours, opacity and label size."
    case motion = "Check the Free Mode speed, acceleration and scroll settings."
    case freeKeys = "Use different Free Mode keys. Check for conflicts with actions, drag, pause and mode switching."
    case noReview = "Review your changes before applying them."
    case noSavedFile = "Save your settings before exporting a copy."
    case draftOpen = "Apply or cancel your changes before working with a configuration file."
    case sourceIncompatible = "The saved file uses another platform or version. Restore will not replace it."
    case transferFile = "Choose a separate regular JSON file of up to 64 KiB. Links and shared files cannot be used."
    case transferInvalid = "Choose a complete Arpino configuration with valid settings and shortcuts."
    case transferVersion = "This file needs a different version of Arpino."
    case transferScope = "This file changes settings outside the import options. Use Restore for a complete Linux backup."
    case transferMac = "Use Import Configuration to bring Mac settings to Linux."
    case noChange = "The chosen configuration matches your current settings."
    case selectionChanged = "The chosen file changed after review. Choose it again."
    case exportExists = "A file with that name already exists. Choose a new name."
    case exportFolder = "Choose a new JSON file in a folder you own outside Arpino’s live configuration folder."
    case verify = "The file was written, but its contents could not be verified. Reopen Settings before continuing."
}

/// This object lives in the settings process. The Qt controls can propose
/// only supported fields. The same compiler and environment builder as the
/// running app decide whether the proposed document can actually be used.
public final class LinuxSettingsEditor {
    private let folder = LinuxConfigurationFolder()
    let path: String
    private(set) var original: Data?
    private(set) var hasDraft = false
    public private(set) var recoveryOnly = false
    public var hasSavedConfiguration: Bool { original != nil && !recoveryOnly }
    var pendingTransfer: LinuxReviewedTransfer?
    public private(set) var document: Data
    private var candidate: Data?
    private(set) var profile: PlatformProfile
    private let guidanceEditor: LinuxGuidanceEditor?
    public var guidance: LinuxGuidanceSettings? { guidanceEditor?.choice }

    public func saveGuidance(_ choice: LinuxGuidanceSettings) throws {
        guard let guidanceEditor else { throw LinuxSettingsError.unreadable }
        try guidanceEditor.save(choice)
    }

    public init(root: String?, packaged: Data, allowRecovery: Bool = false) throws {
        guard let root, let paths = LinuxConfigurationLocation.paths(root: root),
              !folder.isLink(paths.directory), !folder.isLink(paths.configurationFile)
        else { throw LinuxSettingsError.unreadable }
        path = paths.configurationFile
        guidanceEditor = LinuxGuidanceEditor(root: root)
        if folder.exists(path) {
            guard let data = try? folder.read(path, limit: WindowsConfigurationLoader.maximumBytes)
            else { throw LinuxSettingsError.unreadable }
            original = data
        }
        document = original ?? packaged
        let complete = ConfigurationDocument(data: document)
        if original != nil, ConfigurationCompiler.compileCompleteWindowsDocument(complete).normalizedConfiguration != nil {
            profile = .windows // an existing pre-Linux-profile document
        } else {
            profile = .linux
        }
        let normalized = ConfigurationCompiler.compileCompleteDocument(complete, requestedPlatform: profile)
            .normalizedConfiguration
        if normalized == nil || (allowRecovery && normalized.flatMap { try? Self.validate($0) } == nil) {
            guard allowRecovery, original != nil else { throw LinuxSettingsError.invalid }
            if let header = ConfigurationCompiler.inspectStoredDocument(complete),
               header.hasUnsupportedVersion || (header.platformProfile.map { !["linux", "windows"].contains($0) } ?? false) {
                throw LinuxSettingsError.sourceIncompatible
            }
            recoveryOnly = true
        }
    }

    private static let freeKeys = Set(FreeModeKeyBindings.configurationLeaves.map { $0.0 + "." + $0.1 })
    private static let editable = Set([
        "activation", "quickActivation", "dragControl", "inOverlayActions", "grid.matrix",
        "grid.finalKeyHoldMilliseconds", "grid.enableWASDWhileHoldingSpace",
        "appearance.showOnScreenHints", "appearance.backdrop.masterOpacity", "appearance.text.fontSize",
        "appearance.motion.uiAnimations", "appearance.motion.gridOpeningStyle",
        "appearance.grid.lineWidth", "appearance.grid.rainbowEdgeGlow", "appearance.grid.primaryStroke", "appearance.text.primary",
        "appearance.backdrop.solidFallback", "appearance.grid.selectedFill", "appearance.text.backing",
        "freeMode.baseLogicalUnitsPerSecond", "freeMode.easeInMilliseconds", "freeMode.autoOffSeconds",
        "pointer.nudgeStepLogicalUnits", "scroll.lineStep", "scroll.continuousLogicalUnitsPerSecond"
    ]).union(OverlayAppearanceBaseColorway.allCases.flatMap { $0.linuxSettingsPatch.keys }).union(freeKeys)

    private static func apply(_ keys: ArraySlice<String>, value: Any, to object: inout [String: Any]) throws {
        guard let key = keys.first else { throw LinuxSettingsError.unsupported }
        if keys.count == 1 {
            if value is NSNull && (key == "dragControl" || key == "inOverlayActions") {
                object.removeValue(forKey: key)
            } else {
                object[key] = value
            }
        } else {
            guard var nested = object[key] as? [String: Any] else { throw LinuxSettingsError.unsupported }
            try apply(keys.dropFirst(), value: value, to: &nested)
            object[key] = nested
        }
    }

    /// A new edit always withdraws the approval for the previous draft.
    @discardableResult
    public func review(_ patch: Data) throws -> VisualTheme {
        try reviewAppearance(patch).standard
    }

    public func reviewAppearance(_ patch: Data) throws -> (standard: VisualTheme, highContrast: VisualTheme) {
        candidate = nil
        pendingTransfer = nil
        hasDraft = true
        guard !recoveryOnly else { throw LinuxSettingsError.invalid }
        guard patch.count <= WindowsConfigurationLoader.maximumBytes,
              let changes = try? JSONSerialization.jsonObject(with: patch) as? [String: Any],
              var object = try? JSONSerialization.jsonObject(with: document) as? [String: Any]
        else { throw LinuxSettingsError.unsupported }
        for (key, value) in changes {
            guard Self.editable.contains(key) else { throw LinuxSettingsError.unsupported }
            try Self.apply(key.components(separatedBy: ".")[...], value: value, to: &object)
        }
        if let first = (object["activation"] as? [String: Any])?["modifier"] as? String,
           let second = (object["quickActivation"] as? [String: Any])?["modifier"] as? String, first == second {
            throw LinuxSettingsError.duplicateTap
        }
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else { throw LinuxSettingsError.conflict }
        data.append(10)
        guard data.count <= WindowsConfigurationLoader.maximumBytes,
              let valid = ConfigurationCompiler.compileCompleteDocument(
                ConfigurationDocument(data: data), requestedPlatform: profile).normalizedConfiguration
        else {
            throw Self.freeKeys.isDisjoint(with: changes.keys) ? LinuxSettingsError.conflict : .freeKeys
        }
        let themes = try Self.validate(valid)
        hasDraft = !changes.isEmpty
        if hasDraft { candidate = data }
        return themes
    }

    static func validate(_ valid: NormalizedConfiguration) throws -> (standard: VisualTheme, highContrast: VisualTheme) {
        // A fixed preview screen only. Settings has no input or output device.
        let screen = LinuxOutput(name: "Preview", modeWidth: 1920, modeHeight: 1080,
                                 logicalX: 0, logicalY: 0, logicalWidth: 1920, logicalHeight: 1080)
        guard let layout = LinuxDisplayLayout(outputs: [screen]),
              let snapshot = WindowsDisplayMapper.snapshot(
                monitors: layout.monitors, generation: 1, desktopContextGeneration: 1) else { throw LinuxSettingsError.invalid }
        let inputs = WindowsEnvironmentInputs(
            configuration: valid, configurationGeneration: 1, themeGeneration: 1, displaySnapshot: snapshot,
            capability: CapabilitySnapshot(generation: 1, inputMonitoring: false, activeFiltering: false, pointerPosting: false),
            systemAppearance: SystemAppearance(), lastKnownGoodTheme: nil,
            motion: .init(scheduler: DispatchNudgeDeadlineScheduler(), pointerLocation: { nil }))
        switch WindowsEnvironmentBuilder.build(inputs) {
        case .success(let built):
            guard case .success(let appearance) = valid.appearanceInput(),
                  let high = WindowsEnvironmentBuilder.theme(generation: 2, input: appearance,
                        systemAppearance: .init(highContrast: true), lastKnownGood: nil)
            else { throw LinuxSettingsError.appearance }
            return (built.environment.theme, high)
        case .failure(let error):
            switch error.projection {
            case .activationShortcuts: throw LinuxSettingsError.opening
            case .inOverlayActions: throw LinuxSettingsError.actions
            case .gridKeyMatrix: throw LinuxSettingsError.grid
            case .theme, .appearance: throw LinuxSettingsError.appearance
            case .freeModeKeys: throw LinuxSettingsError.freeKeys
            case .freeModeMotion, .nudge: throw LinuxSettingsError.motion
            }
        }
    }

    public func applyReviewed() throws {
        guard let candidate else { throw LinuxSettingsError.noReview }
        try save(candidate, profile: profile)
    }

    func save(_ candidate: Data, profile: PlatformProfile) throws {
        do {
            try folder.replace(path, with: candidate, revision: .reviewed(original))
        } catch let error as LinuxSettingsError { throw error }
        catch { throw LinuxSettingsError.write }
        guard (try? folder.read(path, limit: candidate.count)) == candidate else { throw LinuxSettingsError.verify }
        document = candidate
        original = candidate
        self.profile = profile
        self.candidate = nil
        hasDraft = false
        pendingTransfer = nil
        recoveryOnly = false
    }
}
