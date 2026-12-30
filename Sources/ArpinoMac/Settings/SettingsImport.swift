import AppKit
import ArpinoCore
import CoreTransferable
import SwiftUI

/// A settings file that the person has chosen, before it counts.
struct ImportedSettings: Identifiable {
    /// One setting that is different in the file.
    struct Change: Identifiable {
        let title: String
        let old: String
        let new: String
        var id: String { title }
    }

    let id = UUID()
    let name: String
    let document: SettingsDocument

    @MainActor
    func changes(from old: ArpinoSettings) -> [Change] {
        document.settings.places(differingFrom: old).map { place in
            guard let group = SettingsGroup.all.first(where: { $0.rows.contains { $0.place == place } }),
                  let row = group.rows.first(where: { $0.place == place })
            else {
                // The window has no row for it, so it has only its name in the file.
                return Change(title: place.description, old: old.values[place]?.line ?? "",
                              new: document.settings.values[place]?.line ?? "")
            }
            return Change(title: group.title.contains(row.title) ? group.title : "\(group.title): \(row.title)",
                          old: row.words(in: old), new: row.words(in: document.settings))
        }
    }
}

/// A copy of the settings file, for another place.
struct ExportedSettings: Transferable {
    let text: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.text }
    }
}

extension SettingsEditor {
    func readImport(from url: URL) async {
        // The disk can be slow, macOS can ask the person about the folder, and a file can have thousands of mistakes.
        let document = await Task.detached {
            Result { () throws(SettingsFileProblem) in try SettingsFile.contents(of: url.path).document() }
        }.value
        finishStep()
        let name = url.lastPathComponent
        switch document {
        case .success(let document) where store.isInFile(document):
            tell("“\(name)” is the same as your settings file, so nothing has changed.", at: .file)
        case .success(let document): importedFile = ImportedSettings(name: name, document: document)
        case .failure(let problem): tell("Couldn't import “\(name)”. \(Self.words(for: problem))", at: .file)
        }
    }

    /// The sentence of a problem is about the person's own settings file. This is another one.
    private static func words(for problem: SettingsFileProblem) -> String {
        switch problem {
        case .notAFile: "It is not an ordinary file."
        case .tooLarge: "It is larger than \(SettingsDocument.maximumBytes / 1024) KB."
        case .system(let number): "macOS can't open it: \(String(cString: strerror(number)))."
        case .invalid(let problems): "\(problems.first)"
        default: problem.sentence
        }
    }

    func use(_ file: ImportedSettings) {
        finish()
        // The document has passed its check, so nothing can be wrong with it.
        _ = try? store.change(.file(file.document), name: "Import Settings") { [weak self] saved in
            let undo = saved.isNextUndo ? " Command-Z takes it back." : ""
            let copy = saved.copy.map { " The old file is still there, as “\($0)”." } ?? ""
            self?.tell("Imported “\(file.name)”.\(undo)\(copy)", at: .file)
        }
    }

    func exportHasEnded(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url): tell("Exported to “\(url.lastPathComponent)”.", at: .file)
        case .failure(let error): tell("Couldn't export. \(error.localizedDescription)", at: .file)
        }
    }

    /// Selects the settings file in Finder. If there is none, Arpino makes one that changes no setting. If that is not
    /// possible, Finder shows the folder that is the reason.
    func showFile() {
        if store.canChange, !store.hasFile { _ = try? store.change(.file(.new), name: "") }
        store.finishWriting { [macOS, file = store.file] _ in
            macOS.showInFinder(URL(filePath: file.nearestItem))
        }
    }
}

/// What an import changes, with the question whether to do it.
struct ImportSheet: View {
    let file: ImportedSettings
    let editor: SettingsEditor

    var body: some View {
        let changes = file.changes(from: editor.store.settings)
        VStack(alignment: .leading, spacing: 14) {
            Text("Import “\(file.name)”?").font(.headline)
            if changes.isEmpty {
                Text("It has the settings that you have now. Only the text of your settings file changes.")
            } else {
                Note("It replaces your settings file. What it leaves out gets the default.")
                ScrollView { table(changes) }.frame(maxHeight: 320)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { editor.importedFile = nil }.keyboardShortcut(.cancelAction)
                Button("Import") { editor.use(file) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func table(_ changes: [ImportedSettings.Change]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 8) {
            GridRow {
                Text("Setting")
                Text("Now")
                Text("In the file")
            }
            .font(.callout.bold())
            ForEach(changes) { change in
                Divider()
                GridRow {
                    Text(change.title)
                    Text(change.old).foregroundStyle(.secondary)
                    Text(change.new)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
