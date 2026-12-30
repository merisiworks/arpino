import ArpinoCore
import SwiftUI

/// The parts of the Settings window.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case shortcuts = "Shortcuts"
    case behavior = "Behavior"
    case appearance = "Appearance"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .behavior: "cursorarrow.motionlines"
        case .appearance: "paintbrush"
        }
    }

    /// The pane that has these settings. An import can change some in every pane, and it is in General.
    init(showing places: [SettingsPlace]) {
        let panes = Set(places.map(Self.init(of:)))
        self = panes.count == 1 ? panes.first ?? .general : .general
    }

    private init(of place: SettingsPlace) {
        let shortcuts: [SettingsPlace] = ["shortcuts", "grid", "actions", "drag", "freeMode.keys"]
        let behavior: [SettingsPlace] = ["freeMode", "nudge"]
        if shortcuts.contains(where: place.isIn) {
            self = .shortcuts
        } else if behavior.contains(where: place.isIn) {
            self = .behavior
        } else {
            self = place.isIn("appearance") ? .appearance : .general
        }
    }
}

/// The content of the Settings window: the list of panes, and the chosen one.
struct SettingsView: View {
    @Bindable var editor: SettingsEditor

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsPane.allCases, selection: $editor.pane) { pane in
                Label(pane.rawValue, systemImage: pane.symbol).tag(pane)
            }
            .listStyle(.sidebar)
            .frame(width: 180)
            Divider()
            VStack(spacing: 0) {
                let problems = editor.problems
                if let text = problems.isEmpty ? editor.sentence(at: .top) : problems.sentences {
                    AlertLine(text: text, editor: editor)
                }
                pane.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .sheet(item: $editor.importedFile) { ImportSheet(file: $0, editor: editor) }
        // Another program can break the file at any time.
        .onChange(of: editor.problems) { editor.sayProblems() }
        .onChange(of: editor.isLocked) { editor.stopRecording() }
        .task(id: editor.refusalToRead) { await editor.letPersonReadRefusal() }
    }

    @ViewBuilder
    private var pane: some View {
        switch editor.pane {
        case .general: GeneralPane(editor: editor)
        case .shortcuts:
            GroupsPane(title: "Shortcuts", editor: editor, groups: [
                .shortcuts, .gridKeys, .actionKeys, .drag, .freeModeKeys,
            ])
        case .behavior: GroupsPane(title: "Behavior", editor: editor, groups: [.freeMode, .nudge])
        case .appearance: AppearancePane(editor: editor)
        }
    }
}

/// Says why nothing can be changed, or what has just gone wrong.
private struct AlertLine: View {
    let text: String
    let editor: SettingsEditor

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer()
            Button("Show in Finder") { editor.showFile() }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.12))
        Divider()
    }
}

/// A pane that scrolls.
struct ScrollPane<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                content
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A pane that has only groups of settings.
private struct GroupsPane: View {
    let title: String
    let editor: SettingsEditor
    let groups: [SettingsGroup]

    var body: some View {
        ScrollPane(title: title) {
            ForEach(groups, id: \.title) { GroupView(group: $0, editor: editor) }
        }
        // Each pane starts at its top.
        .id(title)
    }
}

/// A box with a group of settings and the button for their defaults.
private struct GroupView: View {
    let group: SettingsGroup
    let editor: SettingsEditor

    var body: some View {
        SettingsBox(title: group.title) {
            if let note = group.note { Note(note) }
            HStack(alignment: .top, spacing: 40) {
                ForEach(group.columns.indices, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(group.columns[column]) { SettingsRowView(row: $0, editor: editor) }
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                RestoreButton(group: group, editor: editor)
                if let sentence = editor.sentence(in: group) { Note(sentence) }
            }
        }
        .disabled(editor.isLocked)
    }
}

struct SettingsBox<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }
}

struct RestoreButton: View {
    let group: SettingsGroup
    let editor: SettingsEditor

    var body: some View {
        Button("Restore Defaults") { editor.restoreDefaults(of: group) }
            .disabled(editor.changedPlaces(of: group).isEmpty)
            .accessibilityLabel("Restore Defaults: \(group.title)")
    }
}

/// An explanation, or a sentence about the last step.
struct Note: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Why a value is not saved, below its control.
struct Refusal: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}
