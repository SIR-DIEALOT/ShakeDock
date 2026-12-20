import SwiftUI
import AppKit

/// One place that decides how the app moves. Everything is short and has no bounce. Respects macOS "Reduce motion".
enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// "off", "subtle", "normal" or "playful"
    static var style: String { AppState.shared.animationStyle }
    static var enabled: Bool { !reduce && style != "off" }

    /// How far items grow when you point at them.
    static var hoverScale: CGFloat {
        guard enabled else { return 1.0 }
        switch style {
        case "subtle": return 1.05
        case "normal": return 1.08
        default: return 1.12
        }
    }

    /// Opening the ring: a quick ease-out, no bounce, no waiting.
    static var open: Animation? { enabled ? .easeOut(duration: 0.12) : nil }

    /// Everything else: a 0.12 s ease-out. No spring, no overshoot, so nothing wobbles.
    static func spring(_ response: Double = 0.4) -> Animation? {
        enabled ? .easeOut(duration: 0.12) : nil
    }
}
