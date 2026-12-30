import AppKit

/// When an app describes the web pages in its windows. The description costs the app time and memory, so some apps make
/// it only if it is needed.
enum PageDescription: Equatable {
    /// Safari and Chrome make it after the first question.
    case atFirstQuestion
    /// Firefox does so too, but until then its windows look empty.
    case afterAMoment
    /// Other apps that are built on Chromium can need a request: another program sets this attribute.
    ///
    /// - Parameter patience: How many nanoseconds the page can take before the request.
    case onRequest(attribute: String, patience: UInt64)
    /// Such an app, but the person has switched the request off in the settings.
    case never

    /// Whether the app itself is made of web pages. A browser shows the pages of others.
    var isOfWholeApp: Bool {
        switch self {
        case .atFirstQuestion, .afterAMoment: false
        case .onRequest, .never: true
        }
    }
}

extension PageDescription {
    /// Electron has an attribute of its own for this. Its newer versions do not need it, and it can do harm: VS Code
    /// takes Arpino for a screen reader then, and turns off folding and the minimap. So the page gets some time first.
    ///
    /// The Chromium Embedded Framework, for example in Spotify, knows only the attribute that VoiceOver sets, and it
    /// always needs it.
    private static let requests = [
        (framework: "Electron Framework", request: Self.onRequest(
            attribute: "AXManualAccessibility", patience: 1_000_000_000)),
        (framework: "Chromium Embedded Framework", request: Self.onRequest(
            attribute: "AXEnhancedUserInterface", patience: 0)),
    ]

    /// - Parameter asksChromiumApps: Whether the person lets Arpino ask for the description.
    init(ofAppIn bundle: URL?, asksChromiumApps: Bool) {
        func has(_ path: String) -> Bool {
            bundle.map { FileManager.default.fileExists(atPath: $0.appending(path: "Contents/" + path).path) } ?? false
        }
        if let app = Self.requests.first(where: { has("Frameworks/\($0.framework).framework") }) {
            self = asksChromiumApps ? app.request : .never
        } else {
            // This is the browser engine of Firefox and its relatives.
            self = has("MacOS/XUL") ? .afterAMoment : .atFirstQuestion
        }
    }
}

extension LiveAccessibilityReads {
    func pageDescription(of process: pid_t, asksChromiumApps: Bool) -> PageDescription {
        PageDescription(
            ofAppIn: NSRunningApplication(processIdentifier: process)?.bundleURL, asksChromiumApps: asksChromiumApps)
    }

    /// To ask an app twice does no harm.
    func requestPages(of application: AXUIElement, _ attribute: String) {
        AXUIElementSetAttributeValue(application, attribute as CFString, kCFBooleanTrue)
    }
}
