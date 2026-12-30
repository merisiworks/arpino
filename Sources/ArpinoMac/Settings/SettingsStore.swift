import ArpinoCore
import Foundation
import Observation

/// The settings of the person: in the file, in the Settings window and in the rest of the app.
///
/// A change counts at once. Then it goes to the file on a queue of its own, one change after the other. The person can
/// edit the file at the same time, so each write reads it first, and makes there only this one change. If the same
/// setting has another value there now, the change is refused, and the value stays.
@MainActor
@Observable
public final class SettingsStore {
    /// What the file says, with every change that is on its way to it. If the file cannot be used, this is the last one
    /// that could. Before the first read, and without a file, all settings have their defaults.
    private(set) var document = SettingsDocument.new
    /// Why Arpino cannot use the file, or why a change is not in it.
    public var problem: SettingsFileProblem? { fileProblem ?? refusal }
    private(set) var fileProblem: SettingsFileProblem?
    /// Why a change is not in the file. A later change can be there all the same, so this stays until the person has
    /// read it.
    private(set) var refusal: SettingsFileProblem?
    /// Why Arpino cannot write the file, although it can read it. Nil if it can.
    private(set) var lock: SettingsFileProblem?
    /// The file can be read and written, so the person can change single settings.
    private(set) var canChange = false
    /// The settings are those of the person. This is false until the first read has ended, and after it if the file had
    /// an error.
    public private(set) var isKnown = false

    public var settings: ArpinoSettings { document.settings }

    /// Runs after a change of the settings, of the problem, or of what the person can do about them.
    @ObservationIgnored public var onChange: () -> Void = {}
    let file: SettingsFile

    /// The last document that was in the file.
    @ObservationIgnored private var saved = SettingsDocument.new
    /// The text of the file, as the person sees its settings. Nil without a file.
    @ObservationIgnored private var text: Data?
    @ObservationIgnored private var writesUnderWay = 0
    /// The steps that Undo can take back. The latest one is the last.
    @ObservationIgnored private var done: [Step] = []
    /// The steps that Redo can make again.
    @ObservationIgnored private var undone: [Step] = []
    /// The new steps that are on their way to the file, each with the ones that Redo could make again before it.
    @ObservationIgnored private var new: [(step: Step, replaced: [Step])] = []
    private let disk: Disk

    public convenience init(file: SettingsFile) { self.init(file: file, pauseWithoutWatch: 10) }

    /// - Parameter pauseWithoutWatch: If macOS cannot watch the file, Arpino looks again after this many seconds.
    init(file: SettingsFile, pauseWithoutWatch: TimeInterval) {
        self.file = file
        disk = Disk(file: file, pauseWithoutWatch: pauseWithoutWatch)
    }

    // MARK: - Changing

    /// Changes the settings, here and in the file. Throws what is wrong with the change, and then nothing has changed.
    ///
    /// - Parameters:
    ///   - name: What the Undo command says.
    ///   - whenSaved: Runs when the change is in the file.
    /// - Returns: False if the file cannot be changed now, or if another program has changed it in the meantime so that
    ///   this change is not possible. Then nothing has changed either, and `refusal` says why.
    @discardableResult
    func change(
        _ change: SettingsChange, name: String, whenSaved: @escaping @MainActor (Saved) -> Void = { _ in }
    ) throws(SettingsProblems) -> Bool {
        guard canChange || (change.isImport && canImport) else {
            update { lose(fileProblem ?? lock ?? .changeIsLost) }
            return false
        }
        let turn: Turn, seen = text
        do throws(SettingsProblems) {
            turn = Turn(old: document, new: try document.changed(by: change))
        } catch {
            guard error.first.isConflict else { throw error }
            update { lose(.changeDoesNotFit([error.first])) }
            return false
        }
        // The file can have an error, or not exist yet. So an import is saved also if its settings are in use already.
        guard turn.new != turn.old || (change.isImport && turn.new.data != seen) else { return true }
        let step = Step(name: name, turn)
        if turn.new != turn.old {
            new.append((step, replaced: undone))
            (done, undone) = (done + [step], [])
        }
        save(step, as: change.isImport ? .file(turn, over: seen) : .change(turn), whenSaved)
        return true
    }

    /// What has become of a change that is in the file.
    struct Saved: Equatable, Sendable {
        /// The name of the copy of the old file if this was an import.
        let copy: String?
        /// Undo takes it back next.
        let isNextUndo: Bool
    }

    /// A file that has an error cannot be changed, but it can be replaced.
    var canImport: Bool {
        if case .invalid = fileProblem { lock == nil } else { canChange }
    }

    /// Whether there is a file, or a change on its way that makes one.
    var hasFile: Bool { text != nil }

    /// Whether the file has this text, so that an import would change nothing.
    func isInFile(_ document: SettingsDocument) -> Bool { text == document.data }

    private func save(_ step: Step, as work: Disk.Work, _ whenSaved: @escaping @MainActor (Saved) -> Void = { _ in }) {
        update {
            document = step.shown.new
            text = document.data
        }
        writesUnderWay += 1
        disk.save(step, as: work) { [self] answer in
            writesUnderWay -= 1
            // Later changes count here already. The answer to the last one comes after them.
            if writesUnderWay == 0 { takeStepsFromFile() }
            update {
                if let reason = answer.refusal { lose(reason) }
                if writesUnderWay == 0 { use(answer) }
            }
            if answer.refusal == nil { whenSaved(Saved(copy: answer.copy, isNextUndo: done.last === step)) }
        }
    }

    /// Notes why a change is not in the file.
    private func lose(_ reason: SettingsFileProblem) { refusal = refusal?.followed(by: reason) ?? reason }

    // MARK: - Undo

    /// What Undo takes back, and what Redo makes again. Nil if there is nothing.
    var undoName: String? { canChange ? done.last?.name : nil }
    var redoName: String? { canChange ? undone.last?.name : nil }

    /// Takes back the last change. Throws if one of its settings has another value now. Then it can never go back.
    func undo() throws(SettingsProblems) {
        guard canChange, let step = done.popLast() else { return }
        try turnAround(step)
        undone.append(step)
    }

    func redo() throws(SettingsProblems) {
        guard canChange, let step = undone.popLast() else { return }
        try turnAround(step)
        done.append(step)
    }

    private func turnAround(_ step: Step) throws(SettingsProblems) {
        step.shown = Turn(old: document, new: try document.changed(by: step.shown.back))
        save(step, as: .back)
    }

    /// No change is on its way to the file any more. A step that has changed nothing there is none.
    private func takeStepsFromFile() {
        // So it has not ended what Redo could make again.
        for (step, replaced) in new.reversed() {
            if step.wasSaved { break }
            undone = replaced + undone
        }
        new = []
        for step in done + undone { step.shown = step.saved ?? step.shown }
        done.removeAll { $0.saved == nil }
        undone.removeAll { $0.saved == nil }
    }

    // MARK: - Reading

    /// Reads the file, and from then on after each change of it.
    public func reload(then done: @escaping @MainActor () -> Void = {}) {
        disk.read(changed: { [weak self] in self?.reload() }) { [self] answer in
            if writesUnderWay == 0 { update { use(answer) } }
            done()
        }
    }

    /// Runs `done` when no change is on its way to the file any more. It gets the reason if one of them is not there
    /// and the person does not know it yet.
    public func finishWriting(then done: @escaping @MainActor (_ refusal: SettingsFileProblem?) -> Void) {
        guard writesUnderWay > 0 else { return done(refusal) }
        disk.finish { [self] in done(refusal) }
    }

    /// The person has read why a change is not in the file.
    func forgetRefusal() { update { refusal = nil } }

    private func use(_ answer: Answer) {
        if let found = answer.document {
            saved = found
            isKnown = true
        }
        document = saved
        text = answer.text
        (fileProblem, lock) = (answer.problem, answer.lock)
        canChange = answer.document != nil && lock == nil
        // Somebody can have put the file right, but the change is still lost.
        if refusal?.isAboutTheFile == true { refusal = fileProblem ?? lock ?? .changeIsLost }
    }

    /// Tells the app if this has changed something.
    private func update(_ change: () -> Void) {
        let before = (document, problem, canChange, isKnown)
        change()
        if before != (document, problem, canChange, isKnown) { onChange() }
    }
}

private extension SettingsChange {
    var isImport: Bool { if case .file = self { true } else { false } }
}

// MARK: - Steps

/// Two versions of the settings, before and after a change.
private struct Turn: Sendable {
    let old: SettingsDocument
    let new: SettingsDocument

    /// The change that takes it back. It goes only by the settings that differ between the two.
    var back: SettingsChange { .step(from: new, to: old) }
}

/// A change of the person. Undo and Redo turn it around, again and again.
///
/// Another program can have changed the file before this change arrives there. So the file can refuse it, or have it
/// already. Undo must not take back what the other program has done, so it goes by what has happened in the file.
private final class Step: @unchecked Sendable {
    let name: String
    /// The last turn as the window shows it. Only the main thread uses it.
    var shown: Turn
    /// The last turn in the file. Nil if it has changed nothing there. The queue of the disk uses it as long as a
    /// change is on its way to the file, and the main thread only when none is.
    var saved: Turn? { didSet { if saved != nil { wasSaved = true } } }
    /// The step has changed the file at least once.
    private(set) var wasSaved = false

    init(name: String, _ first: Turn) {
        self.name = name
        shown = first
    }
}

// MARK: - The disk

/// What the file has now.
private struct Answer: Sendable {
    /// Nil if the file cannot be used.
    var document: SettingsDocument?
    /// Nil without a file, or if it cannot be read.
    var text: Data?
    /// Why the file cannot be read, or has no settings.
    var problem: SettingsFileProblem?
    /// Why it cannot be written.
    var lock: SettingsFileProblem?
    /// Why the change is not in the file.
    var refusal: SettingsFileProblem?
    /// The name of the copy of the file that an import has replaced.
    var copy: String?
}

/// Does the slow work on a queue: a disk can sleep, and macOS can ask the person about a folder. The order of the work
/// stays, so no later change is lost. Every answer comes on the main thread.
private final class Disk: @unchecked Sendable {
    enum Work: Sendable {
        case change(Turn)
        /// An import. It replaces only the text that the person knows.
        case file(Turn, over: Data?)
        /// Undo or Redo.
        case back
    }

    private let file: SettingsFile
    private let pauseWithoutWatch: TimeInterval
    private let queue = DispatchQueue(label: "works.merisi.arpino.settings", qos: .userInitiated)
    // Only the queue uses these.
    private var watch: SettingsWatch?
    /// Arpino looks at the file again soon, because nobody would report every change.
    private var looksAgain = false

    init(file: SettingsFile, pauseWithoutWatch: TimeInterval) {
        self.file = file
        self.pauseWithoutWatch = pauseWithoutWatch
    }

    func read(changed: @escaping @MainActor @Sendable () -> Void,
              then use: @escaping @MainActor @Sendable (Answer) -> Void) {
        queue.async { [self] in
            // The watch comes first, so that no change falls between the two.
            renewWatch(changed)
            answer(with: found(), to: use)
        }
    }

    /// A link can lead to another place now, or another folder can have the place of an old one. So the places count
    /// only if they are still the same when the watch has begun.
    private func renewWatch(_ changed: @escaping @MainActor @Sendable () -> Void) {
        for _ in 1...3 {
            let places = file.watchedPlaces
            if let watch, watch.isComplete, watch.places == places { return }
            watch = SettingsWatch(places, queue: queue) { DispatchQueue.main.async { changed() } }
        }
        guard !looksAgain else { return }
        looksAgain = true
        queue.asyncAfter(deadline: .now() + pauseWithoutWatch) { [weak self] in
            self?.looksAgain = false
            DispatchQueue.main.async { changed() }
        }
    }

    func save(_ step: Step, as work: Work, then use: @escaping @MainActor @Sendable (Answer) -> Void) {
        queue.async { [self] in answer(with: saving(step, as: work), to: use) }
    }

    func finish(_ done: @escaping @MainActor @Sendable () -> Void) {
        queue.async { DispatchQueue.main.async { done() } }
    }

    private func answer(with answer: Answer, to use: @escaping @MainActor @Sendable (Answer) -> Void) {
        DispatchQueue.main.async { use(answer) }
    }

    private func found() -> Answer {
        var answer = Answer()
        do throws(SettingsFileProblem) {
            let version = try file.read()
            (answer.text, answer.lock) = (version.bytes, version.lock)
            answer.document = try version.document()
        } catch {
            answer.problem = error
        }
        return answer
    }

    private func saving(_ step: Step, as work: Work) -> Answer {
        let last = step.saved
        step.saved = nil
        do throws(SettingsFileProblem) {
            var reason = SettingsFileProblem.busy
            // Another program can write at the same moment. Then the next round reads its file, and makes the change
            // there. Some programs empty the file first, so the rounds wait a little, and an error is not the end.
            for milliseconds in [0, 20, 40, 80, 160] as [UInt32] {
                usleep(milliseconds * 1_000)
                let version = try file.read(), turn: Turn
                do throws(SettingsFileProblem) {
                    switch work {
                    case .change(let wanted):
                        turn = try version.turn(by: .step(from: wanted.old, to: wanted.new))
                    case .file(let wanted, let seen):
                        guard version.bytes == seen else { throw .changedBeforeImport }
                        turn = wanted
                    case .back:
                        guard let last else { return found() }
                        turn = try version.turn(by: last.back)
                    }
                } catch {
                    guard case .invalid = error else { throw error }
                    reason = error
                    continue
                }
                if turn.new.data == version.bytes {
                    return Answer(document: turn.new, text: version.bytes, lock: version.lock)
                }
                var copy: String?
                // While Arpino waits, another folder with the same file can come to this place. So the copy is made
                // last. If the import still fails, it stays: nobody can say later whether a file with its name is it.
                let isReplaced = try file.replace(version, with: turn.new.data) { () throws(SettingsFileProblem) in
                    if case .file = work { copy = try file.keepCopy(of: version) }
                    return copy
                }
                if isReplaced {
                    step.saved = turn
                    return Answer(document: turn.new, text: turn.new.data, copy: copy)
                }
                reason = .busy
            }
            throw reason
        } catch {
            var answer = found()
            answer.refusal = error
            return answer
        }
    }
}

extension SettingsFile.Contents {
    func document() throws(SettingsFileProblem) -> SettingsDocument {
        do { return try SettingsDocument(bytes) } catch { throw .invalid(error) }
    }
}

extension SettingsFile.Version {
    func document() throws(SettingsFileProblem) -> SettingsDocument { try contents?.document() ?? .new }

    fileprivate func turn(by change: SettingsChange) throws(SettingsFileProblem) -> Turn {
        let old = try document()
        do { return Turn(old: old, new: try old.changed(by: change)) } catch { throw .changeDoesNotFit([error.first]) }
    }
}
