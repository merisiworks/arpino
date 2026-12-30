import Testing

/// Many tests change something in the middle of a step. If that never happened, they would prove nothing.
@Suite("The helpers that act in the middle of a step")
struct HookTests {
    /// Has a hook, as the fakes of macOS do.
    private final class Place: Sendable { let hook = Hook() }

    @Test("An action that no thread gets to fails its test when the hook goes")
    func unusedAction() async throws {
        let issues = Locked<[Issue]>([]), test = try #require(Test.current)
        let keepIssues = IssueHandlingTrait.filterIssues { issue in
            issues.append(issue)
            return false
        }
        try await keepIssues.provideScope(for: test, testCase: nil) {
            Hook().once {}
            let used = Hook(), unwanted = Hook()
            used.once {}
            used.pass()
            unwanted.once {}
            unwanted.clear()
        }
        #expect(issues.value.count == 1)
    }

    @Test("Of the actions at the events of a fake, each runs once, at the first event that fits it")
    func events() {
        let hooks = EventHooks<Int>(), runs = Collector<String>()
        for name in ["first even one", "second even one"] {
            hooks.once(at: { $0.isMultiple(of: 2) }) { runs.append(name) }
        }
        hooks.once(at: { $0 == 3 }) { runs.append("three") }
        for event in [1, 2, 3, 3, 4, 6] { hooks.pass(event) }
        #expect(runs.values == ["first even one", "three", "second even one"])
    }

    @Test("A condition that counts the events counts each of them, also those at which another action runs")
    func countedEvents() {
        let hooks = EventHooks<String>(), runs = Collector<String>()
        for number in 1...3 {
            let count = Locked(0)
            let isTheOne = { @Sendable (_: String) in count.update { $0 += 1; return $0 } == number }
            hooks.once(at: isTheOne) { runs.append("action \(number)") }
        }
        for event in ["first", "second", "third"] {
            hooks.pass(event)
            runs.append(event)
        }
        #expect(runs.values == ["action 1", "first", "action 2", "second", "action 3", "third"])
    }

    @Test("If an action keeps its own hook alive, the end of the run finds it")
    func unusedActionInACycle() async {
        await #expect(processExitsWith: .exitCode(1)) {
            let place = Place()
            place.hook.once { _ = place }
        }
        await #expect(processExitsWith: .success) {
            let used = Place(), unused = Place()
            used.hook.once { _ = used }
            used.hook.pass()
            unused.hook.once { _ = unused }
            unused.hook.clear()
        }
    }
}
