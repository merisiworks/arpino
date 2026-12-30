import ArpinoCore
import Foundation

/// Why Arpino cannot use the settings file, or could not save a change.
public enum SettingsFileProblem: Error, Equatable, Sendable {
    case linkLeadsNowhere
    case notAFile
    case tooLarge
    case belongsToAnotherUser
    case othersCanWrite
    /// The same, but through an access control list.
    case listLetsOthersWrite
    /// Arpino uses this file and cannot change it.
    case readOnly
    /// Arpino cannot put a new file into this folder. If there is no file yet, it is the nearest folder that exists.
    case folderIsReadOnly(String)
    /// Another program changes the file again and again.
    case busy
    /// An error number of macOS.
    case system(Int32)
    case invalid(SettingsProblems)
    /// The file has changed, and what the person has just chosen does not fit it any more. If this has happened to
    /// several changes, each of them has its own reason here. An import can be one of them.
    case changeDoesNotFit([SettingsProblem], importToo: Bool = false)
    /// The file is not the one that the person has seen beside the import.
    case changedBeforeImport
    /// The file was not right when the person has changed something. Now it is, but without this change.
    case changeIsLost

    /// The file itself must change before Arpino can save anything. The other problems are about one change.
    var isAboutTheFile: Bool {
        switch self {
        case .busy, .system, .changeDoesNotFit, .changedBeforeImport, .changeIsLost: false
        default: true
        }
    }

    /// What a person has to read who has not read this yet when there is a next problem.
    ///
    /// Each change that does not fit the file has its own reason, so these add up. Most other reasons say that nothing
    /// can be saved at all, so they replace them. A change that comes after a lost one often does not fit the file
    /// either. Then only the first reason is true.
    func followed(by next: Self) -> Self {
        switch (self, next) {
        case let (.changeDoesNotFit(old, wasImport), .changeDoesNotFit(new, isImport)):
            .changeDoesNotFit(old.filter { old in new.allSatisfy { $0.place != old.place } } + new,
                              importToo: wasImport || isImport)
        case let (.changeDoesNotFit(changes, _), .changedBeforeImport),
             let (.changedBeforeImport, .changeDoesNotFit(changes, _)):
            .changeDoesNotFit(changes, importToo: true)
        case (_, .changeDoesNotFit), (_, .changedBeforeImport): self
        default: next
        }
    }

    /// For the menu and the Settings window.
    public var sentence: String { sentence(for: "~/.config/arpino/config.json") }

    /// - Parameter file: The file, as a person writes it in Terminal.
    func sentence(for file: String) -> String {
        switch self {
        case .linkLeadsNowhere: "The settings file or its folder is a link, and there is nothing at its end."
        case .notAFile: "The settings file must be an ordinary file."
        case .tooLarge: "The settings file is larger than \(SettingsDocument.maximumBytes / 1024) KB."
        case .belongsToAnotherUser: "The settings file belongs to another user."
        case .othersCanWrite:
            "Other users can change the settings file. In Terminal, chmod go-w \(file) stops that."
        case .listLetsOthersWrite:
            "An access control list lets other users change the settings file. In Terminal, chmod -N \(file) "
                + "removes it."
        case .readOnly: "The settings file is read-only."
        case .folderIsReadOnly(let folder):
            "Arpino can't write in the folder \((folder as NSString).abbreviatingWithTildeInPath), so it can't save "
                + "your settings."
        case .busy: "Another program keeps changing the settings file, so Arpino couldn't save."
        case .system(let number): "macOS can't open or save the settings file: \(String(cString: strerror(number)))."
        case .invalid(let problems): "The settings file has an error. \(problems.first)"
        case .changeDoesNotFit(let reasons, let importToo):
            "The settings file has changed, and your \(reasons.count == 1 ? "change doesn't" : "changes don't") fit it "
                + "any more. " + reasons.map(\.description).joined(separator: " ")
                + (importToo ? " Nothing was imported either. Import again to see the difference." : "")
        case .changedBeforeImport:
            "The settings file has just changed, so nothing was imported. Import again to see the difference."
        case .changeIsLost: "Arpino couldn't save your last change. Make it again."
        }
    }
}
