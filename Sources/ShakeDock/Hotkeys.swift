import AppKit
import Carbon

struct Hotkey: Codable, Hashable {
    var key: String = "Space"
    var command = false
    var option = true
    var control = true
    var shift = false

    /// Single characters follow the current keyboard layout (so ⌘C stays "C" on Dvorak and friends);
    /// named keys (Space, F-keys, arrows…) use their fixed codes.
    var keyCode: UInt32? {
        if key.count == 1, let c = Keyboard.lookup(key) { return UInt32(c) }
        return HotkeyKeys.codes[key]
    }

    var carbonModifiers: UInt32 {
        (command ? UInt32(cmdKey) : 0) | (option ? UInt32(optionKey) : 0) |
        (control ? UInt32(controlKey) : 0) | (shift ? UInt32(shiftKey) : 0)
    }
}

enum HotkeyKeys {
    static let codes: [String: UInt32] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11,
        "Q": 12, "W": 13, "E": 14, "R": 15, "Y": 16, "T": 17, "O": 31, "U": 32, "I": 34, "P": 35,
        "L": 37, "J": 38, "K": 40, "N": 45, "M": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
        "Space": 49, "Return": 36, "Tab": 48, "Esc": 53, "Delete": 51,
        "F1": 122, "F2": 120, "F3": 99, "F4": 118, "F5": 96, "F6": 97, "F7": 98, "F8": 100,
        "F9": 101, "F10": 109, "F11": 103, "F12": 111,
        "-": 27, "=": 24, "[": 33, "]": 30, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44, "\\": 42, "`": 50,
        "←": 123, "→": 124, "↓": 125, "↑": 126
    ]
    /// Built step by step (one long `+` chain is too much for the Swift compiler on some versions).
    static let names: [String] = {
        var list: [String] = ["Space", "Return", "Tab", "Esc", "Delete"]
        for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" { list.append(String(letter)) }
        for digit in "1234567890" { list.append(String(digit)) }
        for n in 1...12 { list.append("F" + String(n)) }
        let symbols: [String] = ["-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`", "←", "→", "↓", "↑"]
        list.append(contentsOf: symbols)
        return list
    }()
}

/// Finds which physical key types a character on the current keyboard layout.
enum Keyboard {
    /// The key code for `character` (without modifiers), or nil if this layout has no such plain key.
    static func lookup(_ character: String) -> CGKeyCode? {
        let target = character.lowercased()
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        for code in 0..<128 {
            var dead: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &dead, 4, &length, &chars)
            if status == noErr, length > 0,
               String(utf16CodeUnits: chars, count: length).lowercased() == target {
                return CGKeyCode(code)
            }
        }
        return nil
    }

    /// Like lookup, but falls back to the standard US key position.
    static func keyCode(for character: String) -> CGKeyCode {
        if let c = lookup(character) { return c }
        return CGKeyCode(HotkeyKeys.codes[character.uppercased()] ?? 0)
    }
}

extension Hotkey {
    var label: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key
    }
}

/// Global hotkeys through Carbon (no special permission needed, and the key press is consumed).
final class HotkeyManager {
    static let shared = HotkeyManager()
    var onHotkey: ((String) -> Void)?

    private var refs: [EventHotKeyRef] = []
    private var idMap: [UInt32: String] = [:]
    private var handlerInstalled = false
    private var reportedFailures: Set<String> = []

    func register(_ list: [(ringID: String, hotkey: Hotkey)]) {
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        idMap.removeAll()
        installHandlerIfNeeded()

        for (i, item) in list.enumerated() {
            guard let code = item.hotkey.keyCode, item.hotkey.carbonModifiers != 0 else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: OSType(0x53484B44), id: UInt32(i + 1))
            let status = RegisterEventHotKey(code, item.hotkey.carbonModifiers, hkID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref = ref {
                refs.append(ref)
                idMap[hkID.id] = item.ringID
            } else {
                // Another app already owns this combination. Say so once instead of failing silently.
                let label = item.hotkey.label
                if reportedFailures.insert(label).inserted {
                    DispatchQueue.main.async {
                        ToastCenter.shared.show(title: "Hotkey \(label) is taken",
                                                subtitle: "Another app uses it. Pick a different one in Settings.",
                                                symbol: "exclamationmark.triangle.fill", duration: 5)
                    }
                }
            }
        }
    }

    fileprivate func fire(_ id: UInt32) {
        guard let ring = idMap[id] else { return }
        DispatchQueue.main.async { self.onHotkey?(ring) }
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hkID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            HotkeyManager.shared.fire(hkID.id)
            return noErr
        }, 1, &spec, nil, nil)
    }
}
