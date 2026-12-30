import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// A person who reads Arpino's menus and chooses from them, and the app that gets the choices.
@MainActor
final class MenuUser {
    private(set) var menus: AppMenus!
    private(set) var chosen: [AppMenus.Command] = []
    private(set) var updates = 0
    /// True each time the menu opened, and false each time it closed.
    private(set) var openings: [Bool] = []
    var now = ContinuousClock.now

    /// `perform` runs after the choice is recorded.
    init(perform: @escaping (AppMenus.Command) -> Void = { _ in }) {
        // AppKit sends the action of a menu item through the application object.
        _ = NSApplication.shared
        menus = AppMenus(
            perform: { [unowned self] command in
                chosen.append(command)
                perform(command)
            },
            update: { [unowned self] in updates += 1 },
            menuIsOpen: { [unowned self] in openings.append($0) },
            now: { [unowned self] in now })
    }

    /// The menu from top to bottom. A separator is "-". A command stands in brackets, with its keys, and in parentheses
    /// while it cannot be chosen.
    func text(of menu: NSMenu) -> [String] {
        menu.items.filter { !$0.isHidden }.map { item in
            if item.isSeparatorItem { return "-" }
            guard item.action != nil else { return String(repeating: "  ", count: item.indentationLevel) + item.title }
            let words = item.keyEquivalent.isEmpty ? item.title : item.title + " " + Self.keys(of: item)
            return item.isEnabled ? "[\(words)]" : "(\(words))"
        }
    }

    private static func keys(of item: NSMenuItem) -> String {
        let modifiers: [(NSEvent.ModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        return modifiers.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
            + item.keyEquivalent.uppercased()
    }

    /// Chooses a visible item the way AppKit does.
    func choose(_ title: String, in menu: NSMenu) throws {
        let index = try #require(menu.items.firstIndex { $0.title == title && !$0.isHidden }, "\(title)")
        #expect(menu.items[index].isEnabled, "\(title)")
        let before = chosen.count
        menu.performActionForItem(at: index)
        #expect(chosen.count == before + 1, "\(title)")
    }
}

extension MenuContent {
    /// What the app gives the menu while Arpino stands like this.
    static func example(_ state: ListeningState) -> MenuContent {
        var content = MenuContent(state, shortcuts: .testing)
        content.permission = state.runtime.missing == .noPermission ? .missing : .granted
        content.canTurnOnPointerActions = state.tapRuns && state.runtime.phase == .ready
        content.pauseKeys = ArpinoSettings.defaults.runtime.pauseShortcut
        return content
    }
}

extension ListeningState {
    /// Arpino is in this phase, and its status says no more than that. Only the person pauses it.
    static func phase(
        _ phase: RuntimePhase, releaseIsUnconfirmed: Bool = false, tapRuns: Bool = false
    ) -> ListeningState {
        let status: RuntimeStatus = switch phase {
        case .ready: .ready
        case .modeOpen: .modeOpen
        case .paused: .paused
        case .quitting: .quitting
        case .stopped, .unavailable: .stopped
        }
        return ListeningState(
            RuntimeCondition(phase: phase, status: status, releaseIsUnconfirmed: releaseIsUnconfirmed),
            tapRuns: tapRuns, isPausedByPerson: phase == .paused)
    }

    static let ready = ListeningState.phase(.ready, tapRuns: true)

    /// Arpino has stopped for this reason.
    static func after(
        _ reason: RuntimeUnavailableReason, missing: RuntimeUnavailableReason? = nil,
        releaseIsUnconfirmed: Bool = false, tapRuns: Bool = false, isPausedByPerson: Bool = false,
        hasGivenUp: Bool = false
    ) -> ListeningState {
        ListeningState(
            RuntimeCondition(phase: .unavailable, status: .unavailable(reason),
                             releaseIsUnconfirmed: releaseIsUnconfirmed, missing: missing),
            tapRuns: tapRuns, isPausedByPerson: isPausedByPerson, hasGivenUp: hasGivenUp)
    }
}
