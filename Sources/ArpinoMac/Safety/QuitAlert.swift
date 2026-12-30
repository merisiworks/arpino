import AppKit

/// Shows the questions of a Quit.
///
/// The alert is an ordinary window and not a modal one, so that it can go away by itself when the settings are in the
/// file after all. Its window gets the mouse and the keys also while AppKit waits for the answer to the Quit.
@MainActor
public final class QuitAlert: NSObject {
    private let present: @MainActor (NSAlert) -> Void
    private var alert: NSAlert?
    private var answer: (Bool) -> Void = { _ in }

    /// - Parameter present: Brings the alert to the screen. A test keeps it to itself.
    public init(present: @escaping @MainActor (NSAlert) -> Void = QuitAlert.show) { self.present = present }

    /// The answer is true if the person wants to quit.
    public func ask(_ question: MacQuitCoordinator.Question, then answer: @escaping (_ quits: Bool) -> Void) {
        close()
        let alert = NSAlert()
        switch question {
        case .settingsTakeLong:
            alert.messageText = "Arpino is still saving your settings."
            alert.informativeText = "If you quit now, your last change may be lost."
            alert.addButton(withTitle: "Keep Waiting")
            alert.addButton(withTitle: "Quit Anyway")
        case .changeIsLost(let problem):
            alert.messageText = "Not all changes to your settings are saved."
            alert.informativeText = problem.sentence
            alert.addButton(withTitle: "Quit")
        }
        for button in alert.buttons { (button.target, button.action) = (self, #selector(choose)) }
        (self.alert, self.answer) = (alert, answer)
        present(alert)
    }

    public func close() {
        alert?.window.orderOut(nil)
        alert = nil
    }

    @objc private func choose(_ button: NSButton) {
        // The person can hold the mouse on a button while its question goes away and the next one comes.
        guard let alert, alert.buttons.contains(button) else { return }
        let quits = button === alert.buttons.last
        close()
        answer(quits)
    }

    public static func show(_ alert: NSAlert) {
        alert.layout()
        let window = alert.window
        window.level = .modalPanel
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(alert.buttons.first)
    }
}
