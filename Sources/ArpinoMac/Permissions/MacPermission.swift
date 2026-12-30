@preconcurrency import ApplicationServices
import Foundation
import IOKit.hid

/// How much macOS lets Arpino do. Everything that Arpino asks macOS about its one permission is in this file.
///
/// The permission lets Arpino watch the keys, hold keys back, and post pointer events. Arpino reads keys through an
/// active event tap, which macOS allows with this permission alone. Input Monitoring only covers taps that watch
/// without filtering, so Arpino never asks for it.
public enum MacPermission: Equatable, Sendable {
    case missing
    /// Since macOS 27.3, a person can let an app control only the apps that they choose. That is not enough for Arpino:
    /// macOS gives it no keys and drops its clicks.
    case onlySomeApps
    case granted

    /// What macOS answers now. This never shows anything to the person.
    static func now() -> MacPermission {
        // It says yes even if the person chose only one app.
        guard AXIsProcessTrusted() else { return .missing }
        guard let allApps else { return .granted }
        return AXIsProcessTrustedWithOptions(allApps as CFDictionary) ? .granted : .onlySomeApps
    }

    /// Whether macOS takes a release that lets a button go for recovery.
    ///
    /// `CGPreflightPostEventAccess` answers from a copy kept in the process, which macOS does not update when the
    /// permission is given (seen on macOS 27.2). So one yes is enough. If macOS drops the release all the same, the
    /// button stays down, and Arpino sees that (`MacPointerArrivals`).
    static func allowsPointerEvents() -> Bool { CGPreflightPostEventAccess() || now() == .granted }

    /// Asks macOS for the permission. That also puts Arpino where the person can choose it in System Settings.
    static func ask() {
        var question: [String: Any] = allApps ?? [:]
        question[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String] = true
        _ = AXIsProcessTrustedWithOptions(question as CFDictionary)
    }

    /// Whether macOS can answer a request with a message to the person. Since macOS 27.3, it does so only for apps with
    /// an entitlement from Apple, and Arpino has none.
    static var requestShowsMessage: Bool {
        if #available(macOS 27.3, *) { false } else { true }
    }

    /// Whether macOS says that the person has refused to let Arpino post events. That follows the same switch, and
    /// macOS never reports a refusal of the permission itself. This is only a hint, see `MacPermissionPromptRecord`.
    static func isRefused() -> Bool { IOHIDCheckAccess(kIOHIDRequestTypePostEvent) == kIOHIDAccessTypeDenied }

    /// The question about all apps. macOS 27.2 does not know it, because there the permission always covers all apps.
    /// The names are looked up in macOS, so that Arpino also builds with the tools for macOS 27.2.
    static let allApps: [String: String]? = {
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let value = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return [key: value]
    }()

    private static func constant(_ name: String) -> String? {
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        return dlsym(anyLibrary, name).map { $0.load(as: Unmanaged<CFString>.self).takeUnretainedValue() as String }
    }
}
