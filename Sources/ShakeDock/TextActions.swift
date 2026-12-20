import AppKit
import AVFoundation
import ApplicationServices

// MARK: - Reading the selected text

enum SelectionReader {
    /// Reads the selection in the app you're in: directly if the app allows it, otherwise by copying
    /// (your clipboard is put back afterwards).
    static func grab(allowCopyFallback: Bool, completion: @escaping (String?) -> Void) {
        guard AXIsProcessTrusted() else { completion(nil); return }
        if let s = axSelectedText(), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            completion(s)
            return
        }
        guard allowCopyFallback else { completion(nil); return }
        copyFallback(completion)
    }

    private static func axSelectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        // An unresponsive app must not freeze the ring: give up quickly instead of waiting the default ~6 s.
        AXUIElementSetMessagingTimeout(system, 0.3)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef = focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(focusedRef, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.3)
        var textRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &textRef) == .success else {
            return nil
        }
        return textRef as? String
    }

    /// Apps where Command-C copies something other than text (files, images, layers), so it's never sent there.
    private static let neverCopy: Set<String> = [
        "com.apple.finder", "com.apple.Photos", "com.figma.Desktop", "com.microsoft.Excel",
        "com.apple.iWork.Numbers", "com.apple.iWork.Keynote", "com.apple.Preview"
    ]

    private static func copyFallback(_ completion: @escaping (String?) -> Void) {
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, neverCopy.contains(id) {
            completion(nil)
            return
        }
        let pb = NSPasteboard.general

        // Remember the clipboard so it can be put back. If it is huge, don't risk it: skip the copy trick.
        var saved: [[(NSPasteboard.PasteboardType, Data)]] = []
        var total = 0
        for item in pb.pasteboardItems ?? [] {
            var parts: [(NSPasteboard.PasteboardType, Data)] = []
            for t in item.types {
                if let data = item.data(forType: t) {
                    total += data.count
                    parts.append((t, data))
                }
            }
            saved.append(parts)
        }
        guard total < 40_000_000 else { completion(nil); return }

        let before = pb.changeCount

        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: Keyboard.keyCode(for: "c"), keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: Keyboard.keyCode(for: "c"), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        // Wait for the app to answer (slow apps need longer than a fixed 0.18 s), but not forever.
        var tries = 0
        func check() {
            tries += 1
            let changed = pb.changeCount != before
            guard changed || tries >= 14 else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: check)
                return
            }
            var text: String?
            if changed {
                text = pb.string(forType: .string)
                pb.clearContents()
                var items: [NSPasteboardItem] = []
                for parts in saved {
                    let it = NSPasteboardItem()
                    for (t, data) in parts { it.setData(data, forType: t) }
                    items.append(it)
                }
                if !items.isEmpty { pb.writeObjects(items) }
            }
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            completion((trimmed?.isEmpty ?? true) ? nil : trimmed)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: check)
    }
}

// MARK: - Actions you can do with text

enum TextActions {
    private static let synth = AVSpeechSynthesizer()

    private static func copy(_ s: String, title: String = "Copied") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        let preview = s.count > 60 ? String(s.prefix(60)) + "…" : s
        ToastCenter.shared.show(title: title, subtitle: preview, symbol: "doc.on.clipboard.fill", duration: 2.5)
    }

    private static func percentEncoded(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func titleCase(_ s: String) -> String { s.capitalized }

    private static func escapeForAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    static func items(for raw: String?) -> [RadialItem] {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return [RadialItem(title: "Nothing selected", symbol: "text.cursor")]
        }

        // Things that depend on what the text is come first
        var contextual: [RadialItem] = []
        if let r = Calculator.searchResult(text) {
            contextual.append(RadialItem(title: "= \(r)", symbol: "equal.circle.fill",
                                         badge: r.count <= 9 ? r : String(r.prefix(8)) + "…",
                                         action: { Calculator.copy(r) }))
        }
        if let lines = UnitConverter.convert(text), let first = lines.first {
            contextual.append(RadialItem(title: first, symbol: "arrow.left.arrow.right", action: {
                copy(first, title: "Converted")
                ToastCenter.shared.show(title: lines.first ?? "", subtitle: lines.dropFirst().joined(separator: "   "),
                                        symbol: "arrow.left.arrow.right", duration: 4)
            }))
        }

        var common: [RadialItem] = []
        common.append(RadialItem(title: "Define", symbol: "character.book.closed.fill", action: {
            if let u = URL(string: "dict://" + percentEncoded(String(text.prefix(60)))) { NSWorkspace.shared.open(u) }
        }))
        common.append(RadialItem(title: "Change case", symbol: "textformat", submenu: [
            RadialItem(title: "UPPERCASE", symbol: "textformat.size.larger", action: { copy(text.uppercased()) }),
            RadialItem(title: "lowercase", symbol: "textformat.size.smaller", action: { copy(text.lowercased()) }),
            RadialItem(title: "Title Case", symbol: "textformat", action: { copy(titleCase(text)) })
        ]))
        common.append(RadialItem(title: synth.isSpeaking ? "Stop reading" : "Read aloud", symbol: "speaker.wave.2.fill", action: {
            if synth.isSpeaking {
                synth.stopSpeaking(at: .immediate)
            } else {
                synth.speak(AVSpeechUtterance(string: String(text.prefix(3000))))
            }
        }))
        common.append(RadialItem(title: "Copy as plain text", symbol: "doc.plaintext.fill", action: { copy(text) }))
        common.append(RadialItem(title: "Save to Notes", symbol: "note.text.badge.plus", action: {
            let body = escapeForAppleScript(text)
            SystemControls.osaAsync("tell application \"Notes\" to make new note with properties {body:\"<div>\(body)</div>\"}")
            ToastCenter.shared.show(title: "Saved to Notes", subtitle: String(text.prefix(60)),
                                    symbol: "note.text", duration: 2.5)
        }))
        common.append(RadialItem(title: "Share", symbol: "square.and.arrow.up", submenu: [
            RadialItem(title: "Mail", symbol: "envelope.fill", action: {
                NSApp.activate(ignoringOtherApps: true)
                NSSharingService(named: .composeEmail)?.perform(withItems: [text])
            }),
            RadialItem(title: "Messages", symbol: "message.fill", action: {
                NSApp.activate(ignoringOtherApps: true)
                NSSharingService(named: .composeMessage)?.perform(withItems: [text])
            })
        ]))
        common.append(RadialItem(title: "Count", symbol: "number", action: {
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
            ToastCenter.shared.show(title: "\(words) words", subtitle: "\(text.count) characters · \(lines) lines",
                                    symbol: "number", duration: 3.5)
        }))

        return Array((contextual + common).prefix(ConfigStore.maxPerRing))
    }
}

// MARK: - Simple unit conversion ("5 km", "72 f", "10 lb")

enum UnitConverter {
    private enum Kind { case length, mass, volume, speed, temp }

    private static let table: [String: (Kind, Double)] = [
        "m": (.length, 1), "meter": (.length, 1), "meters": (.length, 1), "metre": (.length, 1), "metres": (.length, 1),
        "km": (.length, 1000), "kilometer": (.length, 1000), "kilometers": (.length, 1000),
        "cm": (.length, 0.01), "mm": (.length, 0.001),
        "mi": (.length, 1609.344), "mile": (.length, 1609.344), "miles": (.length, 1609.344),
        "ft": (.length, 0.3048), "foot": (.length, 0.3048), "feet": (.length, 0.3048),
        "in": (.length, 0.0254), "inch": (.length, 0.0254), "inches": (.length, 0.0254),
        "yd": (.length, 0.9144), "yard": (.length, 0.9144), "yards": (.length, 0.9144),
        "kg": (.mass, 1), "g": (.mass, 0.001),
        "lb": (.mass, 0.45359237), "lbs": (.mass, 0.45359237), "pound": (.mass, 0.45359237), "pounds": (.mass, 0.45359237),
        "oz": (.mass, 0.0283495231), "ounce": (.mass, 0.0283495231), "ounces": (.mass, 0.0283495231),
        "l": (.volume, 1), "liter": (.volume, 1), "litre": (.volume, 1), "liters": (.volume, 1), "litres": (.volume, 1),
        "ml": (.volume, 0.001), "gal": (.volume, 3.785411784), "gallon": (.volume, 3.785411784),
        "kmh": (.speed, 1.0 / 3.6), "kph": (.speed, 1.0 / 3.6), "mph": (.speed, 0.44704), "m/s": (.speed, 1),
        "c": (.temp, 0), "f": (.temp, 0), "k": (.temp, 0)
    ]

    /// 4 significant figures for small numbers, but never scientific notation or lost integer digits
    /// for ordinary sizes (12345 stays 12345, not "1.234e+04").
    private static func fmt(_ v: Double) -> String {
        guard v.isFinite else { return "?" }
        if v == 0 { return "0" }
        let mag = abs(v)
        if mag >= 1e12 || mag < 1e-4 { return String(format: "%.4g", v) }
        let decimals = max(0, 3 - Int(floor(log10(mag))))
        var s = String(format: "%.\(decimals)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    static func convert(_ text: String) -> [String]? {
        let pattern = #"^\s*(-?\d+(?:[.,]\d+)?)\s*°?\s*([A-Za-z/]+)\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let nr = Range(m.range(at: 1), in: text), let ur = Range(m.range(at: 2), in: text),
              let value = Double(text[nr].replacingOccurrences(of: ",", with: ".")) else { return nil }
        let rawUnit = text[ur].lowercased()
        let unit = rawUnit == "m/s" ? "m/s" : rawUnit.replacingOccurrences(of: "/", with: "")
        guard let (kind, factor) = table[unit] else { return nil }
        let shown = "\(text[nr]) \(text[ur])"

        switch kind {
        case .temp:
            switch unit {
            case "c": return ["\(shown) = \(fmt(value * 9 / 5 + 32)) °F", "\(fmt(value + 273.15)) K"]
            case "f": return ["\(shown) = \(fmt((value - 32) * 5 / 9)) °C", "\(fmt((value - 32) * 5 / 9 + 273.15)) K"]
            default: return ["\(shown) = \(fmt(value - 273.15)) °C", "\(fmt((value - 273.15) * 9 / 5 + 32)) °F"]
            }
        default:
            let base = value * factor
            var targets: [(String, Double)] = []
            switch kind {
            case .length:
                let metric: Set<String> = ["km", "kilometer", "kilometers", "m", "meter", "meters", "metre", "metres", "cm", "mm"]
                if metric.contains(unit) {
                    targets = [("mi", 1609.344), ("ft", 0.3048), ("in", 0.0254)]
                } else {
                    targets = [("km", 1000), ("m", 1), ("cm", 0.01)]
                }
            case .mass:
                if unit == "kg" || unit == "g" {
                    targets = [("lb", 0.45359237), ("oz", 0.0283495231)]
                } else {
                    targets = [("kg", 1), ("g", 0.001)]
                }
            case .volume:
                if unit == "gal" || unit == "gallon" {
                    targets = [("L", 1), ("mL", 0.001)]
                } else {
                    targets = [("gal", 3.785411784)]
                }
            default:
                if unit == "mph" {
                    targets = [("km/h", 1.0 / 3.6), ("m/s", 1)]
                } else if unit == "m/s" {
                    targets = [("km/h", 1.0 / 3.6), ("mph", 0.44704)]
                } else {
                    targets = [("mph", 0.44704), ("m/s", 1)]
                }
            }
            let results = targets.map { "\(fmt(base / $0.1)) \($0.0)" }
            guard let first = results.first else { return nil }
            return ["\(shown) = \(first)"] + results.dropFirst()
        }
    }
}
