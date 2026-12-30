import Carbon.HIToolbox
import Foundation
import ArpinoCore

/// Reads what the keyboard layout in use prints on each key, so that the key names on screen match the person's
/// keyboard. It asks macOS about the layout and never sees a key press. The names do not change what a key does.
enum MacKeyboardLegend {
    /// The legend of the Latin layout in use, or the US one after an error. While a layout of another script is in use,
    /// such as Russian or Japanese, macOS names the Latin layout that was used last. Those keyboards print both. Text
    /// Input Sources only work on the main thread.
    @MainActor
    static func current() -> KeyLegend {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let data = layoutData(of: source)
        else { return .unitedStates }
        return legend(layoutData: data, keyboardType: UInt32(LMGetKbdType()))
    }

    /// The legend a layout's own data describes for one keyboard type.
    static func legend(layoutData: Data, keyboardType: UInt32) -> KeyLegend {
        var typed: [Set<KeyModifier>: [String: String]] = [:]
        for level in KeyLegend.levels {
            for key in KeyLegend.printableKeys + KeyLegend.extraKeys {
                guard let code = MacInputEventAdapter.keyCodes[key] else { continue }
                typed[level, default: [:]][key] = character(
                    layoutData, keyCode: code, modifiers: level, keyboardType: keyboardType)
            }
        }
        return KeyLegend.make(typed)
    }

    private static func layoutData(of source: TISInputSource) -> Data? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }

    /// What one key types. A dead key (an accent waiting for a letter) gives the accent itself, which is what its key
    /// cap shows.
    private static func character(
        _ layoutData: Data, keyCode: UInt16, modifiers: Set<KeyModifier>, keyboardType: UInt32
    ) -> String? {
        // Layout data shorter than its own header is not a layout.
        guard layoutData.count >= MemoryLayout<UCKeyboardLayout>.size else { return nil }
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let modifierKeys = (modifiers.contains(.shift) ? shiftKey : 0) | (modifiers.contains(.option) ? optionKey : 0)
        let status = layoutData.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDisplay), UInt32(modifierKeys >> 8), keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}

/// Updates `KeyLegends` when the person changes the keyboard layout.
@MainActor
public final class MacKeyboardLegendMonitor {
    /// macOS sends this to every process when the keyboard layout changes.
    static let layoutChanged = Notification.Name(
        "com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged")

    private let read: @MainActor () -> KeyLegend
    private let allProcesses: NotificationCenter
    private let onChange: @MainActor () -> Void
    private var observation: MacCancellation?

    /// `onChange` runs when key names have changed, so that the menu and open windows can show the new ones.
    public convenience init(onChange: @escaping @MainActor () -> Void) {
        self.init(
            read: { MacKeyboardLegend.current() }, allProcesses: DistributedNotificationCenter.default(),
            onChange: onChange)
    }

    init(
        read: @escaping @MainActor () -> KeyLegend,
        allProcesses: NotificationCenter,
        onChange: @escaping @MainActor () -> Void
    ) {
        self.read = read
        self.allProcesses = allProcesses
        self.onChange = onChange
    }

    /// Installs the legend of now and follows each change.
    public func start() {
        KeyLegends.install(read())
        guard observation == nil else { return }
        observation = allProcesses.observe(Self.layoutChanged) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    private func refresh() {
        if KeyLegends.install(read()) { onChange() }
    }
}
