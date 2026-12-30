import Foundation
import Testing

/// Promises from `docs/threat-model.md` that hold for the whole source tree, so no test of one type can prove them.
///
/// Each rule names the system calls that it watches and every file that may use them. The test fails when another file
/// starts to use one, and also when a listed file stops, so a list is never out of date. If you must change a list,
/// change the threat model too.
@Suite("Rules for the whole source tree")
struct SourceRulesTests {
    struct Rule: Sendable, CustomTestStringConvertible {
        let promise: String
        let calls: String
        /// The folder that the rule is not about.
        var outside: String?
        var files: Set<String> = []

        var testDescription: String { promise }
    }

    static let rules = [
        // The pointer and the keyboard
        Rule(promise: "One file posts pointer events",
             calls: #"\.post\(tap:|\.postToPid\("#,
             files: ["MacPointerPoster.swift"]),
        Rule(promise: "One place turns Pointer Actions on",
             calls: #"\.switchOn\(\)"#,
             files: ["PointerActionsController.swift"]),
        Rule(promise: "One event tap hears keys, mouse buttons and scrolling. Another one hears moves, for a moment",
             calls: #"tapCreate\("#,
             files: ["MacActivationTap.swift", "MacEventListener.swift"]),
        Rule(promise: "One file asks macOS whether a key is down",
             calls: #"CGEventSource\.(keyState|flagsState)|NSEvent\.modifierFlags"#,
             files: ["MacInputEventAdapter.swift"]),
        Rule(promise: "One file watches how the mouse moves, only during a drag",
             calls: "addGlobalMonitorForEvents|addLocalMonitorForEvents",
             files: ["MacMouseWatch.swift"]),

        // The safety kernel, see `docs/architecture.md`
        Rule(promise: "Other code sees the kernel through its interface, except where it is made and handed over",
             calls: #"\bSafetyKernel\b"#,
             outside: "Sources/ArpinoCore/Safety",
             files: ["AppDelegate.swift", "AppRuntime.swift", "MacSafetyKernelFactory.swift"]),

        // Permissions
        Rule(promise: "One file asks macOS about the permission that Arpino needs",
             calls: "AXIsProcessTrusted|CGRequestPostEventAccess|CGPreflightPostEventAccess|IOHIDCheckAccess",
             files: ["MacPermission.swift"]),
        Rule(promise: "Only a button in Settings asks for screen recording",
             calls: "CGRequestScreenCaptureAccess",
             files: ["GeneralPane.swift"]),
        Rule(promise: "Arpino never asks for Input Monitoring",
             calls: "CGRequestListenEventAccess|IOHIDRequestAccess"),

        // Other apps
        Rule(promise: "Two files ask other apps: one about their windows and controls, one about changes in a window",
             calls: "AXUIElementCreate|AXUIElementCopy|AXObserverCreate",
             files: ["LiveAccessibilityReads.swift", "WindowObserver.swift"]),
        Rule(promise: "One file changes something in another app",
             calls: "AXUIElementSetAttributeValue",
             files: ["PageDescription.swift"]),
        Rule(promise: "Arpino never presses a control or a key through Accessibility",
             calls: "AXUIElementPerformAction|AXUIElementPostKeyboardEvent"),
        Rule(promise: "One file reads the names of controls",
             calls: #"kAX(Title|Description|Help)Attribute|"AX(Title|Description|Help)""#,
             files: ["LiveAccessibilityReads.swift"]),
        Rule(promise: "One file reads the value of a control, and only the number of a slider",
             calls: #"kAXValueAttribute|"AXValue""#,
             files: ["LiveAccessibilityReads.swift"]),
        Rule(promise: "Arpino never reads what else a control contains",
             calls: #"kAX(SelectedText|SelectedTextRange|PlaceholderValue|URL|Filename|Document)Attribute"#
                 + #"|"AX(SelectedText|URL|Document)""#),
        Rule(promise: "Two files ask macOS about windows: which gets a click, where a menu is, and System Settings",
             calls: "CGWindowListCopyWindowInfo|windowNumber\\(at:",
             files: ["WindowOnTop.swift", "PermissionHelp.swift"]),
        Rule(promise: "Arpino never reads the title of a window or the name of its app",
             calls: "kCGWindowName|kCGWindowOwnerName"),

        // Pictures of the screen
        Rule(promise: "One file takes pictures of the screen, for the loupe",
             calls: "SCScreenshotManager|SCStream|CGDisplayCreateImage|CGWindowListCreateImage",
             files: ["ScreenRegionCapture.swift"]),
        Rule(promise: "One file decides whether the login session is safe",
             calls: "CGSessionCopyCurrentDictionary",
             files: ["MacRuntimeLifecycleSafetyMonitor.swift"]),
        Rule(promise: "Arpino never uses the camera or the microphone",
             calls: "AVCapture|AVAudio"),

        // The way out of the app
        Rule(promise: "Arpino has no network code",
             calls: "URLSession|URLRequest|NWConnection|NWListener|CFSocket|CFStreamCreate|import Network"),
        Rule(promise: "Two files write to the macOS log, and one of them only in a Debug build",
             calls: #"Logger\(|os_log|OSSignposter|NSLog\(|\bprint\(|debugPrint\("#,
             files: ["MacLifecycleLog.swift", "MacPointerStepLog.swift"]),
        Rule(promise: "Arpino never reads the clipboard",
             calls: #"pasteboardItems|\.string\(forType:|\.data\(forType:"#),
        Rule(promise: "Arpino runs no scripts and no other programs. Two files make macOS open Arpino itself",
             calls: #"\bProcess\(\)|\bProcess\.run|NSAppleScript|NSUserAppleScriptTask|posix_spawn|\bexec[lv]"#
                 + #"|\bpopen\(|(?<!case |\.)\bsystem\(|openApplication"#,
             files: ["ArpinoMain.swift", "MacSingleInstanceGuard.swift"]),

        // The build
        Rule(promise: "Apple's command line tools can build Arpino, so it uses no macro that comes only with Xcode",
             calls: #"@State\b|@Entry\b|@Animatable\b|#Preview\b"#),
    ]

    /// The folder, the name and the code of each source file of the app.
    private static let sources: [(folder: String, file: String, code: String)] = {
        // A comment may name a call that the code must not make. A `//` in quotes is not a comment.
        let comment = try! NSRegularExpression(
            pattern: #"("""[\s\S]*?"""|"(?:\\.|[^"\\\n])*")|//[^\n]*|/\*[\s\S]*?\*/"#)
        let files = FileManager.default.enumerator(
            at: RepositoryFiles.root.appending(path: "Sources"), includingPropertiesForKeys: nil)
        return (files?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }.map { url in
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let whole = NSRange(text.startIndex..., in: text)
            return (url.deletingLastPathComponent().path, url.lastPathComponent,
                    comment.stringByReplacingMatches(in: text, range: whole, withTemplate: "$1"))
        }
    }()

    @Test("Only the listed files make a watched system call", arguments: rules)
    func onlyListedFilesMakeTheCall(_ rule: Rule) {
        #expect(Self.sources.count > 100, "The source files were not found.")
        let users = Self.sources.filter { source in
            if let outside = rule.outside, source.folder.hasSuffix(outside) { return false }
            return source.code.range(of: rule.calls, options: .regularExpression) != nil
        }.map(\.file)
        #expect(Set(users) == rule.files)
    }

    /// The tests run in a Debug build, so none of them can see what a released Arpino writes.
    @Test("Only a Debug build has the log of the pointer steps")
    func stepLogInADebugBuild() throws {
        let code = try #require(Self.sources.first { $0.file == "MacPointerStepLog.swift" }).code
        let inARelease = code.replacing(/#if DEBUG\n[\s\S]*?#(else|endif)/, with: "")
        #expect(code.contains("logger.notice") && !inARelease.lowercased().contains("logger"))
    }
}
