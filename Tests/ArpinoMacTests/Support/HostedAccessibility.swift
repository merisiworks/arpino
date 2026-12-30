import AppKit
import SwiftUI
import Testing

/// A SwiftUI view in a window outside every display, read the way VoiceOver reads it.
@MainActor
final class HostedAccessibility {
    private let assistiveApp: EnhancedUserInterfaceScope
    private let host: NSView
    private let window: NSWindow

    init(_ view: some View, size: CGSize) throws {
        assistiveApp = try EnhancedUserInterfaceScope.begin()
        host = NSHostingView(rootView: view)
        window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
    }

    func close() {
        window.close()
        assistiveApp.end()
    }

    /// All elements, after SwiftUI has shown the latest change.
    func elements() -> [HostedAccessibilityElement] {
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        host.layoutSubtreeIfNeeded()
        return HostedAccessibilityElement(object: host).subtree()
    }

    /// The element with this identifier, if there is exactly one.
    func element(_ identifier: String) -> HostedAccessibilityElement? {
        let matches = elements().filter { $0.identifier == identifier }
        return matches.count == 1 ? matches[0] : nil
    }

    /// What VoiceOver reads for the element with this identifier.
    func text(_ identifier: String) -> String? {
        element(identifier).flatMap { [$0.label, $0.textValue, $0.title].compactMap { $0 }.first { !$0.isEmpty } }
    }
}

/// One accessibility element. The elements of SwiftUI answer the methods of `NSAccessibility` but declare no protocol
/// that Swift can see, so they are read by the names of these methods.
@MainActor
struct HostedAccessibilityElement {
    let object: NSObject

    private func value(_ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key))
            || object.responds(to: NSSelectorFromString("is" + key.prefix(1).uppercased() + key.dropFirst()))
            ? object.value(forKey: key) : nil
    }

    var role: NSAccessibility.Role? {
        (value("accessibilityRole") as? String).map(NSAccessibility.Role.init(rawValue:))
    }
    var identifier: String { value("accessibilityIdentifier") as? String ?? "" }
    var label: String? { value("accessibilityLabel") as? String }
    var title: String? { value("accessibilityTitle") as? String }
    var names: [String] { [label, title].compactMap { $0 } }
    var textValue: String? { value("accessibilityValue") as? String }
    /// The state of a switch or a checkbox. Nil for every other element.
    var isOn: Bool? { (value("accessibilityValue") as? NSNumber)?.boolValue }
    var isEnabled: Bool? { (value("accessibilityEnabled") as? NSNumber)?.boolValue }
    var children: [HostedAccessibilityElement] {
        ((value("accessibilityChildren") as? [Any]) ?? []).compactMap {
            ($0 as? NSObject).map(HostedAccessibilityElement.init(object:))
        }
    }

    func subtree(depth: Int = 0) -> [HostedAccessibilityElement] {
        guard depth < 40 else { return [self] }
        return [self] + children.flatMap { $0.subtree(depth: depth + 1) }
    }
}

/// SwiftUI makes its accessibility elements only after an assistive app has set `AXEnhancedUserInterface` for the whole
/// app, as VoiceOver does. This sets it for one test and then puts back the value that was there. If there is no value
/// to put back, the test fails instead of guessing one.
///
/// AppKit offers this attribute only through two old methods that Swift reports as deprecated, so they are called by
/// name.
@MainActor
struct EnhancedUserInterfaceScope {
    static let attribute = "AXEnhancedUserInterface"
    let prior: Bool

    static func read() -> Bool? {
        let value = NSApp.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: attribute)
        return (value?.takeUnretainedValue() as? NSNumber)?.boolValue
    }

    static func write(_ value: Bool) {
        _ = NSApp.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: value), with: attribute)
    }

    static func begin() throws -> EnhancedUserInterfaceScope {
        _ = NSApplication.shared
        let prior = try #require(read() as Bool?, "\(attribute) cannot be read, so its earlier value is unknown")
        write(true)
        let scope = EnhancedUserInterfaceScope(prior: prior)
        guard read() == true else {
            scope.end()
            throw CannotBeEnabled()
        }
        return scope
    }

    func end() {
        Self.write(prior)
    }

    struct CannotBeEnabled: Error {}
}
