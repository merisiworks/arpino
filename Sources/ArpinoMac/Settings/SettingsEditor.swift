import ArpinoCore
import Observation
import ServiceManagement
import SwiftUI

/// The values that a person has seen when they began to choose others. Another program can change the file before they
/// have finished, and then its values stay.
typealias SeenValues = [SettingsPlace: JSONValue?]

/// What a person does in the Settings window.
///
/// Every change goes to the store at once. So this type has only what is not in the file: a text in a field, a slider
/// that moves, colors on trial, the recorder that listens, and a sentence about the last step.
@MainActor
@Observable
final class SettingsEditor {
    /// A text that somebody has typed and that is no setting yet.
    struct TypedText {
        let text: String
        let field: SettingsField
        let seen: SeenValues
        /// Later entries have larger numbers. Undo takes back the last one.
        let number: Int
        /// Why it cannot be one.
        var refusal: String?
    }

    /// A color that is not saved yet.
    struct ColorTrial {
        let values: [SettingsPlace: JSONValue]
        let seen: SeenValues
        let change: String
        let number: Int
    }

    /// Where a sentence stands.
    enum Spot: Equatable {
        case top, loginItem, file
        case setting(SettingsPlace)
    }

    let store: SettingsStore
    let macOS: MacOSChoices

    // Only what the person sees can wait to be saved. So a refused value is gone when they turn to something else.
    var pane = SettingsPane.general { didSet { if pane != oldValue { finish() } } }
    /// The look that the Appearance pane shows and changes.
    var look: OverlayLook { didSet { if look != oldValue { finish() } } }

    private(set) var typed: [SettingsPlace: TypedText] = [:]
    private(set) var slider: (row: SettingsRow, values: [SettingsPlace: JSONValue], seen: SeenValues)?
    /// By the control that they belong to.
    private(set) var colors: [SettingsPlace: ColorTrial] = [:]
    /// How many texts and colors the person has tried.
    @ObservationIgnored private var entries = 0
    /// The last colors with which everything could be read. The preview keeps them.
    private var readableColors: [SettingsPlace: JSONValue] = [:]
    private(set) var recording: KeySlot?
    /// The settings when the recorder began to listen. Only the pressed key tells which of them have to change.
    @ObservationIgnored private(set) var seenByRecorder: ArpinoSettings?
    // The panels in which macOS asks for a file.
    var isImporting = false
    var isExporting = false
    /// The chosen file, until the person has looked at its changes.
    var importedFile: ImportedSettings?
    private var notice: (text: String, spot: Spot)?
    private(set) var keyboardLayout = KeyLegends.current
    // What macOS has said last.
    private(set) var loginItem = SMAppService.Status.notFound
    private(set) var allowsScreenRecording = false
    /// Another app has the keys for Pause and Resume.
    var pauseKeysAreTaken = false
    /// The person is at this window, and not in another app.
    var hasFocus = false { didSet { if hasFocus { sayProblems() } } }
    /// The problems that VoiceOver has read already.
    @ObservationIgnored private var saidProblems: [SettingsFileProblem] = []

    /// Gets true when a recorder begins to listen, and false when it ends.
    @ObservationIgnored private let recordingChanged: (Bool) -> Void
    /// VoiceOver reads these sentences, because they appear away from the focus.
    @ObservationIgnored var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    /// The text field with the cursor forgets its own Undo history.
    @ObservationIgnored var forgetTyping: () -> Void = {}
    /// After this time, a person has read a sentence at the top of the window.
    @ObservationIgnored var readingTime = Duration.seconds(2)
    /// The color panel of macOS does not say when the person has finished, so a color counts after this time.
    @ObservationIgnored var colorPause = Duration.milliseconds(300)
    @ObservationIgnored private var colorIsWaiting: Task<Void, Never>?
    @ObservationIgnored var locale = Locale.current

    init(store: SettingsStore, macOS: MacOSChoices = MacOSChoices(), recordingChanged: @escaping (Bool) -> Void) {
        self.store = store
        self.macOS = macOS
        self.recordingChanged = recordingChanged
        look = MacSystemAppearanceProvider.current().highContrast ? .highContrast : .standard
    }

    // MARK: - Changes

    /// The value in use, or the one on trial.
    func value(at place: SettingsPlace) -> JSONValue? {
        slider?.values[place] ?? colors[place]?.values[place]
            ?? colors.values.lazy.compactMap { $0.values[place] }.first ?? store.settings.values[place]
    }

    /// The value of a checkbox.
    func isOn(_ row: SettingsRow) -> Binding<Bool> {
        Binding { self.value(at: row.place) == true } set: { self.change([row.place: .boolean($0)], in: row) }
    }

    func change(_ values: [SettingsPlace: JSONValue], seen: SeenValues = [:], in row: SettingsRow) {
        finishStep()
        if let refusal = save(values, seen: seen, name: row.change) { tell(refusal, at: .setting(row.place)) }
    }

    /// Gives a sentence if the settings file cannot have these values. Then nothing changes. If only another program is
    /// the reason, the store says so at the top of the window.
    func save(_ values: [SettingsPlace: JSONValue], seen: SeenValues = [:], name: String) -> String? {
        do throws(SettingsProblems) {
            try store.change(.values(values, seen: seen), name: name)
            // A refused text in the field of such a value is out of date.
            for place in values.keys { typed[place] = nil }
            return nil
        } catch {
            return SettingsRow.sentence(for: error.first)
        }
    }

    /// - Parameter settings: Those that the person saw. Without them, the ones of now count.
    func seen(at places: some Sequence<SettingsPlace>, in settings: ArpinoSettings? = nil) -> SeenValues {
        let values = (settings ?? store.settings).values
        return Dictionary(uniqueKeysWithValues: places.map { ($0, values[$0]) })
    }

    private func isOutOfDate(_ seen: SeenValues) -> Bool { seen.contains { store.settings.values[$0.key] != $0.value } }

    func restoreDefaults(of group: SettingsGroup) {
        finish()
        let spot = Spot.setting(group.rows[0].place)
        var places = changedPlaces(of: group), others: [String] = []
        while true {
            let defaults = places.map { ($0, ArpinoSettings.defaults.values[$0] ?? .null) }
            do throws(SettingsProblems) {
                try store.change(.values(Dictionary(uniqueKeysWithValues: defaults)), name: "Restore Defaults")
                guard !others.isEmpty else { return }
                return tell("These have their defaults too, because they had one of these keys: "
                    + others.joined(separator: ", ") + ".", at: spot)
            } catch {
                // A setting of another group can have one of the default keys. Then it gets its own default too.
                guard let other = error.places.first(where: { place in !places.contains(where: place.isIn) }) else {
                    return tell(SettingsRow.sentence(for: error.first), at: spot)
                }
                places.append(other)
                others.append(SettingsRow.at(other)?.title ?? other.description)
            }
        }
    }

    /// The settings of a group that do not have their defaults.
    func changedPlaces(of group: SettingsGroup) -> [SettingsPlace] {
        ArpinoSettings.defaults.places(differingFrom: store.settings).filter(group.has)
    }

    // MARK: - What waits

    /// Takes everything that waits, so that the next change is a step of its own.
    func finishStep() {
        notice = nil
        takeWhatWaits()
        forgetTyping()
    }

    /// What the settings file refuses stays in its control, with a sentence.
    func takeWhatWaits() {
        stopRecording()
        for (place, text) in typed where text.refusal == nil { takeText(at: place) }
        takeSlider()
        takeColors()
    }

    /// The person leaves the pane, the window closes, or Arpino quits. What the settings file refuses is gone then.
    func finish() {
        finishStep()
        dropWhatWaits()
        importedFile = nil
    }

    /// Whether there was a text or a color that is not saved.
    @discardableResult
    func dropWhatWaits() -> Bool {
        guard !typed.isEmpty || !colors.isEmpty else { return false }
        (typed, colors, readableColors) = ([:], [:], [:])
        forgetTyping()
        return true
    }

    /// The last text or color that is not saved: what the Edit menu calls it, and how to drop it.
    private var lastEntry: (change: String, drop: () -> Void)? {
        let text = typed.max { $0.value.number < $1.value.number }
        let color = colors.max { $0.value.number < $1.value.number }
        if let (place, text) = text, text.number > color?.value.number ?? 0 {
            return (text.field.change, { self.typed[place] = nil })
        }
        return color.map { place, color in
            (color.change, { (self.colors[place], self.readableColors) = (nil, [:]) })
        }
    }

    /// Drops only the colors that are not saved, also those that are still a text.
    func dropColors() {
        let places = OverlayLook.allCases.map { SettingsRow.colors(in: $0).place }
        typed = typed.filter { text in !places.contains { text.key.isIn($0) } }
        (colors, readableColors) = ([:], [:])
    }

    private func nextNumber() -> Int {
        entries += 1
        return entries
    }

    // MARK: Texts

    func text(in field: SettingsField) -> String { typed[field.place]?.text ?? field.text }

    func type(_ text: String, in field: SettingsField) {
        // SwiftUI also sends a text that nobody has changed.
        guard text != self.text(in: field) else { return }
        let seen = typed[field.place]?.seen ?? seen(at: field.places)
        typed[field.place] = text == field.text ? nil
            : TypedText(text: text, field: field, seen: seen, number: nextNumber())
    }

    /// Return was pressed, or the field has lost the focus.
    func takeText(at place: SettingsPlace) {
        guard var text = typed.removeValue(forKey: place) else { return }
        text.refusal = text.field.take(text.text, text.seen)
        if text.refusal == nil { forgetTyping() } else { typed[place] = text }
        // A color can wait for another one.
        if let refusal = refusal(at: place) { announce(refusal) }
    }

    // MARK: Sliders

    /// The slider moves. Only the preview shows it.
    func slide(to values: [SettingsPlace: JSONValue], in row: SettingsRow) {
        if slider == nil { finishStep() }
        typed[row.place] = nil
        slider = (row, values, slider?.seen ?? seen(at: values.keys))
    }

    /// The person has let go of the slider.
    func takeSlider() {
        guard let slider else { return }
        self.slider = nil
        change(slider.values, seen: slider.seen, in: slider.row)
    }

    // MARK: Colors

    /// Shows a color in the preview. If a text cannot be read with it, the color waits for the one below that text.
    func attempt(
        _ values: [SettingsPlace: JSONValue], seen: SeenValues? = nil, name: String, at place: SettingsPlace
    ) {
        if colors.isEmpty { finishStep() }
        typed[place] = nil
        let together = colors.values.reduce(values) { $0.merging($1.values) { new, _ in new } }
        // The first trial of a color counts.
        let seen = colors.values.reduce(seen ?? self.seen(at: values.keys)) { $0.merging($1.seen) { _, old in old } }
        let isReadable = refusal(of: together) == nil, values = isReadable ? together : values
        if isReadable { colors = [:] }
        colors[place] = ColorTrial(
            values: values, seen: seen.filter { values[$0.key] != nil }, change: name, number: nextNumber())
        if refusal(of: values) == nil { readableColors = values }
    }

    private func refusal(of values: [SettingsPlace: JSONValue]) -> String? {
        do throws(SettingsProblems) {
            _ = try store.document.changed(by: .values(values))
            return nil
        } catch {
            return SettingsRow.sentence(for: error.first)
        }
    }

    func takeColors() {
        for (place, trial) in colors where refusal(of: trial.values) == nil {
            colors[place] = nil
            if let refusal = save(trial.values, seen: trial.seen, name: trial.change) {
                tell(refusal, at: .setting(place))
            }
        }
        if colors.isEmpty { readableColors = [:] }
    }

    func takeColorsSoon() {
        colorIsWaiting?.cancel()
        colorIsWaiting = Task { [weak self, colorPause] in
            try? await Task.sleep(for: colorPause)
            guard !Task.isCancelled, let self else { return }
            takeColors()
            if let refusal = colors.keys.lazy.compactMap(self.refusal(at:)).first { announce(refusal) }
        }
    }

    /// What the preview shows.
    var shownSettings: ArpinoSettings {
        let values = readableColors.merging(slider?.values ?? [:]) { $1 }
        if values.isEmpty { return store.settings }
        return (try? store.document.changed(by: .values(values)))?.settings ?? store.settings
    }

    // MARK: - Undo

    /// What Undo takes back. Nil if there is nothing. What is not saved comes first, one entry after the other.
    var undoName: String? { lastEntry?.change ?? store.undoName }

    /// What Redo makes again. Nil if there is nothing, or if something waits that Redo would save before it: every new
    /// change ends Redo.
    var redoName: String? {
        let waits = slider != nil || typed.values.contains { $0.refusal == nil }
            || colors.values.contains { refusal(of: $0.values) == nil }
        return waits ? nil : store.redoName
    }

    func undo() {
        guard let lastEntry else { return step(store.undo) }
        lastEntry.drop()
        forgetTyping()
    }

    func redo() { step(store.redo) }

    /// Shows the place of the window where the step has changed something.
    private func step(_ step: () throws(SettingsProblems) -> Void) {
        finishStep()
        let old = store.settings
        do throws(SettingsProblems) {
            try step()
        } catch {
            return tell("The settings file has changed, so this step isn't possible any more. "
                + SettingsRow.sentence(for: error.first), at: .top)
        }
        let places = store.settings.places(differingFrom: old)
        guard !places.isEmpty else { return }
        // What still waits for one of these settings is out of date.
        typed = typed.filter { !isOutOfDate($0.value.seen) }
        if colors.values.contains(where: { isOutOfDate($0.seen) }) { (colors, readableColors) = ([:], [:]) }
        pane = SettingsPane(showing: places)
        look = OverlayLook.allCases.first { look in
            places.allSatisfy { place in look.places.contains(where: place.isIn) }
        } ?? look
    }

    // MARK: - Keys

    func startRecording(_ slot: KeySlot) {
        finishStep()
        seenByRecorder = store.settings
        recording = slot
        recordingChanged(true)
        announce(Self.advice(for: slot))
    }

    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        recordingChanged(false)
    }

    func keyboardLayoutChanged() { keyboardLayout = KeyLegends.current }

    /// The name of a key on the keyboard in use. A view that asks for it shows a change of the layout too.
    func name(of key: String) -> String {
        _ = keyboardLayout
        return KeyLegends.name(of: key)
    }

    func locksTheScreen(_ shortcut: ActivationShortcut?) -> Bool {
        _ = keyboardLayout
        return shortcut?.locksTheScreen == true
    }

    func words(for row: SettingsRow) -> String {
        _ = keyboardLayout
        return row.words(in: store.settings)
    }

    // MARK: - What macOS decides

    /// The person can also change it in System Settings.
    func readMacOSChoices() {
        loginItem = macOS.loginItem()
        allowsScreenRecording = macOS.allowsScreenRecording()
    }

    // MARK: - Sentences

    /// What the recorder of this key waits for. It takes no taps.
    private static func advice(for slot: KeySlot) -> String {
        switch SettingsRow.at(slot.place)?.control {
        case .shortcut(let kinds, _)?:
            "Press a key with modifiers, or F13 to F20. Escape keeps the old one."
                + (kinds == .keys ? "" : " For a tap, use the menu on the left.")
        default: "Press a key. Escape keeps the old one."
        }
    }

    func tell(_ text: String, at spot: Spot) {
        notice = (text, spot)
        announce(text)
    }

    func sentence(at spot: Spot) -> String? { notice?.spot == spot ? notice?.text : nil }

    func sentence(in group: SettingsGroup) -> String? {
        if let recording, group.has(recording.place) { return Self.advice(for: recording) }
        guard case .setting(let place)? = notice?.spot, group.has(place) else { return nil }
        return notice?.text
    }

    /// Why a text or a color is not saved.
    func refusal(at place: SettingsPlace) -> String? {
        typed[place]?.refusal ?? colors[place].flatMap { refusal(of: $0.values) }.map { "Not saved yet. " + $0 }
    }

    /// Why a change is not in the file, while the person can read it at the top of the window.
    var refusalToRead: SettingsFileProblem? { hasFocus && store.problem == store.refusal ? store.refusal : nil }

    /// When the person has had the time to read it, the menu and the next Quit do not say it again. Here it stays until
    /// the next step, or until the file is right.
    func letPersonReadRefusal() async {
        guard let refusal = refusalToRead else { return }
        try? await Task.sleep(for: readingTime)
        guard !Task.isCancelled, refusalToRead == refusal else { return }
        if !refusal.isAboutTheFile { notice = (refusal.sentence, .top) }
        store.forgetRefusal()
    }

    /// The store cannot change the file.
    var isLocked: Bool { !store.canChange }

    /// Why the last change is not in the file, and why the window cannot change it.
    var problems: [SettingsFileProblem] {
        let problems = [store.problem, store.lock].compactMap(\.self)
        return problems.first == problems.last ? Array(problems.prefix(1)) : problems
    }

    /// VoiceOver reads each problem once, when the person is at this window.
    func sayProblems() {
        let problems = problems
        saidProblems.removeAll { !problems.contains($0) }
        guard hasFocus else { return }
        let new = problems.filter { !saidProblems.contains($0) }
        saidProblems += new
        if !new.isEmpty { announce(new.sentences) }
    }
}

extension [SettingsFileProblem] {
    var sentences: String { map(\.sentence).joined(separator: " ") }
}

/// A text field: what it shows, and what a typed text does.
struct SettingsField {
    /// Everything that its text changes. The first one is its own setting.
    let places: [SettingsPlace]
    /// What the Edit menu calls a change of it.
    let change: String
    /// What the settings say.
    let text: String
    /// Takes a typed text. Gives a sentence if that is not possible.
    let take: @MainActor (String, SeenValues) -> String?

    var place: SettingsPlace { places[0] }
}
