import AppKit
import Testing

@MainActor
@Suite("Reading a view as VoiceOver does")
struct HostedAccessibilityTests {
    private struct SomeError: Error {}

    @Test("The mark of an assistive app goes back to its earlier value, also after an error", arguments: [false, true])
    func markOfAnAssistiveApp(earlier: Bool) throws {
        _ = NSApplication.shared
        let original = try #require(EnhancedUserInterfaceScope.read() as Bool?)
        defer {
            EnhancedUserInterfaceScope.write(original)
            #expect(EnhancedUserInterfaceScope.read() == original)
        }
        EnhancedUserInterfaceScope.write(earlier)
        try #require(EnhancedUserInterfaceScope.read() == earlier)

        let scope = try EnhancedUserInterfaceScope.begin()
        #expect(scope.prior == earlier && EnhancedUserInterfaceScope.read() == true)
        scope.end()
        #expect(EnhancedUserInterfaceScope.read() == earlier)

        #expect(throws: SomeError.self) {
            let scope = try EnhancedUserInterfaceScope.begin()
            defer { scope.end() }
            #expect(EnhancedUserInterfaceScope.read() == true)
            throw SomeError()
        }
        #expect(EnhancedUserInterfaceScope.read() == earlier)
    }
}
