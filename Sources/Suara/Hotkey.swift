import AppKit

/// Global hold-to-talk. The main dictation key is configurable (modifier
/// keys via flagsChanged; F-keys via keyDown/keyUp); Right Command is the
/// structured-dictation key. Requires Accessibility permission.
final class Hotkey {
    enum Kind { case plain, structured }

    struct KeyDef {
        let code: UInt16
        let flag: NSEvent.ModifierFlags?  // nil for non-modifier keys
    }

    static let keyMap: [String: KeyDef] = [
        "right_option": KeyDef(code: 61, flag: .option),
        "left_option": KeyDef(code: 58, flag: .option),
        "right_command": KeyDef(code: 54, flag: .command),
        "right_shift": KeyDef(code: 60, flag: .shift),
        "f9": KeyDef(code: 101, flag: nil),
        "f10": KeyDef(code: 109, flag: nil),
    ]

    static let labels: [String: String] = [
        "right_option": "Right ⌥ (Option)",
        "left_option": "Left ⌥ (Option)",
        "right_command": "Right ⌘ (Command)",
        "right_shift": "Right ⇧ (Shift)",
        "f9": "F9",
        "f10": "F10",
    ]

    private var monitors: [Any] = []
    private var heldCode: UInt16?
    private var mainKey: KeyDef
    private let structuredKey = KeyDef(code: 54, flag: .command)
    private let onPress: (Kind) -> Void
    private let onRelease: (Kind) -> Void

    init(
        mainKeyName: String, onPress: @escaping (Kind) -> Void,
        onRelease: @escaping (Kind) -> Void
    ) {
        self.mainKey = Hotkey.keyMap[mainKeyName] ?? Hotkey.keyMap["right_option"]!
        self.onPress = onPress
        self.onRelease = onRelease

        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: {
            [weak self] event in self?.handleFlags(event)
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp], handler: {
            [weak self] event in self?.handleKey(event)
        }) {
            monitors.append(monitor)
        }
    }

    func setMainKey(_ name: String) {
        if let def = Hotkey.keyMap[name] { mainKey = def }
    }

    private func handleFlags(_ event: NSEvent) {
        let code = event.keyCode
        if let flag = mainKey.flag, code == mainKey.code {
            update(code: code, down: event.modifierFlags.contains(flag), kind: .plain)
        } else if code == structuredKey.code, mainKey.code != structuredKey.code {
            update(
                code: code, down: event.modifierFlags.contains(structuredKey.flag!),
                kind: .structured)
        }
    }

    private func handleKey(_ event: NSEvent) {
        guard mainKey.flag == nil, event.keyCode == mainKey.code else { return }
        if event.type == .keyDown {
            if event.isARepeat { return }
            update(code: event.keyCode, down: true, kind: .plain)
        } else {
            update(code: event.keyCode, down: false, kind: .plain)
        }
    }

    private func update(code: UInt16, down: Bool, kind: Kind) {
        if down, heldCode == nil {
            heldCode = code
            onPress(kind)
        } else if !down, heldCode == code {
            heldCode = nil
            onRelease(kind)
        }
    }
}
