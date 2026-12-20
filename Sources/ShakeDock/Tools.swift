import SwiftUI
import AppKit

enum ColorTool {
    private static var sampler: NSColorSampler?

    static func pick() {
        DispatchQueue.main.async {
            let s = NSColorSampler()
            sampler = s
            s.show { color in
                sampler = nil
                guard let c = color?.usingColorSpace(.sRGB) else { return }
                let r = Int(round(c.redComponent * 255))
                let g = Int(round(c.greenComponent * 255))
                let b = Int(round(c.blueComponent * 255))
                let text = AppState.shared.colorFormat == "rgb"
                    ? "rgb(\(r), \(g), \(b))"
                    : String(format: "#%02X%02X%02X", r, g, b)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                ToastCenter.shared.show(title: text, subtitle: "Colour copied to clipboard", swatch: Color(nsColor: c))
            }
        }
    }
}
