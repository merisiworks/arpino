import ArpinoCore
import CoreGraphics
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// How Arpino finds controls, what macOS decides about it, and the settings file itself.
struct GeneralPane: View {
    let editor: SettingsEditor

    var body: some View {
        ScrollPane(title: "General") {
            GuidanceBox(editor: editor)
            LoupeBox(editor: editor)
            SettingsBox(title: "Mac") {
                LoginItemToggle(editor: editor)
                Toggle(SettingsRow.chromiumApps.title, isOn: editor.isOn(.chromiumApps)).disabled(editor.isLocked)
                Note("Some of these apps, such as Spotify, show their controls only when another app asks for them. "
                    + "Arpino asks if the controls do not appear by themselves. Such an app can use a little more "
                    + "memory then. If you turn this off, that counts from the next launch of the app.")
            }
            FileBox(editor: editor)
        }
        .onAppear(perform: editor.readMacOSChoices)
        // The person may come back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            editor.readMacOSChoices()
        }
    }
}

private struct GuidanceBox: View {
    let editor: SettingsEditor

    var body: some View {
        let isGuided = editor.isOn(.guidance)
        SettingsBox(title: SettingsRow.guidance.title) {
            Picker(SettingsRow.guidance.title, selection: isGuided) {
                Text("Guided").tag(true)
                Text("Off").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Note(isGuided.wrappedValue ? guidedNote : offNote)
            if isGuided.wrappedValue {
                Toggle(SettingsRow.automaticMove.title, isOn: editor.isOn(.automaticMove))
            }
        }
        .disabled(editor.isLocked)
    }

    private var guidedNote: String {
        let keys = editor.store.settings.runtime.actionKeys
        return "Arpino outlines a button or a text field in the square that you choose, if it belongs to the front "
            + "window. If there are several, Tab and Shift-Tab go through them. After the last grid key, it can "
            + "outline a control near that spot. Arpino never clicks by itself: press "
            + "\(editor.name(of: keys[.click])) to click, or \(editor.name(of: keys[.confirm])) for the selected "
            + "action."
    }

    private var offNote: String {
        "When you release the last grid key, Arpino does the selected action at that exact spot, if Pointer Actions "
            + "is on. To look for a control near your choice, press \(editor.name(of: GridKeys.findControl)) after "
            + "one or two keys."
    }
}

// MARK: - What macOS decides

/// The login item and the permission for the loupe. They are not in the settings file, because macOS keeps them. The
/// Finder is here too.
struct MacOSChoices {
    var loginItem: () -> SMAppService.Status = { SMAppService.mainApp.status }
    var openAtLogin: (Bool) throws -> Void = { isOn in
        if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
    var allowsScreenRecording: () -> Bool = { CGPreflightScreenCaptureAccess() }
    /// Only a click on a button may call this. A changed file or an import must never open a question of macOS.
    var requestScreenRecording: () -> Void = { _ = CGRequestScreenCaptureAccess() }
    var showInFinder: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
}

private extension SettingsEditor {
    /// The switch then shows what macOS says, also if that is not what the person has asked for.
    func openAtLogin(_ isOn: Bool) {
        finishStep()
        if (try? macOS.openAtLogin(isOn)) == nil { tell("macOS didn't accept this change.", at: .loginItem) }
        readMacOSChoices()
    }

    /// macOS asks a person only once. After a No, only System Settings can change the answer.
    func allowScreenRecording() {
        finishStep()
        macOS.requestScreenRecording()
        readMacOSChoices()
        guard !allowsScreenRecording else { return }
        tell("If macOS doesn't ask, turn Arpino on in System Settings → Privacy & Security → Screen & System Audio "
            + "Recording. If it is on there already, quit Arpino and open it again.",
             at: .setting(SettingsRow.loupe.place))
    }
}

private struct LoginItemToggle: View {
    let editor: SettingsEditor

    var body: some View {
        let loginItem = editor.loginItem
        // An app that was never a login item is `.notFound` for macOS. That means off, and the person can turn it on.
        Toggle("Open Arpino at login", isOn: Binding(
            get: { [.enabled, .requiresApproval].contains(loginItem) }, set: { editor.openAtLogin($0) }
        ))
        if loginItem == .requiresApproval {
            // Until then macOS can refuse the switch, and its answer does not say why.
            Note("Approve Arpino in System Settings → General → Login Items & Extensions.")
        } else if let refusal = editor.sentence(at: .loginItem) {
            Refusal(text: refusal)
        }
    }
}

private struct LoupeBox: View {
    let editor: SettingsEditor

    var body: some View {
        let isOn = editor.isOn(.loupe)
        SettingsBox(title: "Loupe") {
            Toggle(SettingsRow.loupe.title, isOn: isOn).disabled(editor.isLocked)
            Note("The loupe helps you to choose the small cell. Clicks still land at the real spot. While it is open, "
                + "Arpino takes a picture of the square about three times a second. The pictures stay on this Mac and "
                + "are never saved. The loupe works in the display grid. When Arpino outlines a control, it closes.")
            if isOn.wrappedValue {
                SettingsRowView(row: .magnification, editor: editor).frame(width: 300).disabled(editor.isLocked)
                // macOS keeps this permission, so it does not need the file.
                if !editor.allowsScreenRecording {
                    HStack {
                        Text("The loupe needs the Screen Recording permission.")
                        Button("Allow Screen Recording…") { editor.allowScreenRecording() }
                    }
                    Note("macOS asks one more time when the loupe opens for the first time. Choose Allow there.")
                    if let advice = editor.sentence(in: .loupe) { Note(advice) }
                }
            }
        }
    }
}

// MARK: - The file

private struct FileBox: View {
    @Bindable var editor: SettingsEditor

    var body: some View {
        SettingsBox(title: "Settings file") {
            Text((editor.store.file.path as NSString).abbreviatingWithTildeInPath).monospaced().textSelection(.enabled)
            Note("You can edit this file too. When you save it, the change counts at once, or as soon as the open mode "
                + "closes.")
            HStack {
                Button("Show in Finder") { editor.showFile() }
                Button("Import…") { editor.isImporting = true }
                    .disabled(!editor.store.canImport)
                    .fileImporter(isPresented: $editor.isImporting, allowedContentTypes: [.item]) { choice in
                        if case .success(let url) = choice { Task { await editor.readImport(from: url) } }
                    }
                    // `.config` is a hidden folder.
                    .fileDialogBrowserOptions(.includeHiddenFiles)
                Button("Export…") { editor.isExporting = true }
                    .disabled(editor.store.fileProblem != nil)
                    .fileExporter(
                        isPresented: $editor.isExporting, item: ExportedSettings(text: editor.store.document.data),
                        contentTypes: [.json], defaultFilename: "config.json"
                    ) { editor.exportHasEnded($0) }
            }
            if let sentence = editor.sentence(at: .file) { Note(sentence) }
        }
    }
}
