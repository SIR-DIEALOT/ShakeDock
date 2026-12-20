import SwiftUI
import AppKit

struct ExcludedApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}

final class AppState: ObservableObject {
    static let shared = AppState()
    private let d = UserDefaults.standard

    // Shake
    @Published var sensitivity: Double { didSet { d.set(sensitivity, forKey: "sensitivity") } }
    @Published var flickSelect: Bool { didSet { d.set(flickSelect, forKey: "flickSelect") } }
    @Published var excluded: [ExcludedApp] {
        didSet { d.set(try? JSONEncoder().encode(excluded), forKey: "excludedApps") }
    }

    // Look & feel
    @Published var ringScale: Double { didSet { d.set(ringScale, forKey: "ringScale") } }
    @Published var accentHex: String { didSet { d.set(accentHex, forKey: "accentHex") } }
    @Published var ringStyle: String { didSet { d.set(ringStyle, forKey: "ringStyle") } }   // glass / dark / light
    /// off / subtle / normal / playful
    @Published var animationStyle: String { didSet { d.set(animationStyle, forKey: "animationStyle") } }
    @Published var soundsOn: Bool { didSet { d.set(soundsOn, forKey: "soundsOn") } }
    @Published var autoUpdate: Bool { didSet { d.set(autoUpdate, forKey: "autoUpdate") } }
    /// off / auto / pomodoro / song / both
    @Published var progressMode: String { didSet { d.set(progressMode, forKey: "progressMode") } }
    @Published var typeToSearch: Bool { didSet { d.set(typeToSearch, forKey: "typeToSearch") } }
    @Published var angleDegrees: Bool { didSet { d.set(angleDegrees, forKey: "angleDegrees") } }
    @Published var selectionActions: Bool { didSet { d.set(selectionActions, forKey: "selectionActions") } }
    @Published var musicSearch: Bool { didSet { d.set(musicSearch, forKey: "musicSearch") } }
    @Published var selectionByCopy: Bool { didSet { d.set(selectionByCopy, forKey: "selectionByCopy") } }

    // Tray
    @Published var removeAfterDragOut: Bool { didSet { d.set(removeAfterDragOut, forKey: "removeAfterDragOut") } }
    @Published var trayAutoClearMinutes: Int { didSet { d.set(trayAutoClearMinutes, forKey: "trayAutoClearMinutes") } }

    // Clipboard

    // Music + tools
    @Published var songPopup: Bool { didSet { d.set(songPopup, forKey: "songPopup") } }
    @Published var colorFormat: String { didSet { d.set(colorFormat, forKey: "colorFormat") } }   // hex / rgb

    // Pomodoro
    @Published var workMinutes: Int { didSet { d.set(workMinutes, forKey: "workMinutes") } }
    @Published var shortBreakMinutes: Int { didSet { d.set(shortBreakMinutes, forKey: "shortBreakMinutes") } }
    @Published var longBreakMinutes: Int { didSet { d.set(longBreakMinutes, forKey: "longBreakMinutes") } }
    @Published var cyclesBeforeLong: Int { didSet { d.set(cyclesBeforeLong, forKey: "cyclesBeforeLong") } }

    var accentColor: Color { Color(hex: accentHex) }
    var reversalsNeeded: Int { max(3, 7 - Int(sensitivity.rounded())) }
    var minSwing: CGFloat { 40 }

    init() {
        let d = UserDefaults.standard
        sensitivity = d.object(forKey: "sensitivity") as? Double ?? 3
        flickSelect = d.object(forKey: "flickSelect") as? Bool ?? true
        if let data = d.data(forKey: "excludedApps"),
           let list = try? JSONDecoder().decode([ExcludedApp].self, from: data) { excluded = list } else { excluded = [] }

        ringScale = d.object(forKey: "ringScale") as? Double ?? 1.0
        accentHex = d.string(forKey: "accentHex") ?? "#0A84FF"
        ringStyle = d.string(forKey: "ringStyle") ?? "glass"
        soundsOn = d.object(forKey: "soundsOn") as? Bool ?? false
        autoUpdate = d.object(forKey: "autoUpdate") as? Bool ?? true
        animationStyle = d.string(forKey: "animationStyle") ?? "normal"
        let savedMode = d.string(forKey: "progressMode") ?? "both"
        progressMode = savedMode == "schedule" ? "auto" : (savedMode == "all" ? "both" : savedMode)
        typeToSearch = d.object(forKey: "typeToSearch") as? Bool ?? true
        angleDegrees = d.object(forKey: "angleDegrees") as? Bool ?? true
        selectionActions = d.object(forKey: "selectionActions") as? Bool ?? true
        musicSearch = d.object(forKey: "musicSearch") as? Bool ?? true
        selectionByCopy = d.object(forKey: "selectionByCopy") as? Bool ?? false

        removeAfterDragOut = d.object(forKey: "removeAfterDragOut") as? Bool ?? true
        trayAutoClearMinutes = d.object(forKey: "trayAutoClearMinutes") as? Int ?? 0


        songPopup = d.object(forKey: "songPopup") as? Bool ?? true
        colorFormat = d.string(forKey: "colorFormat") ?? "hex"

        workMinutes = d.object(forKey: "workMinutes") as? Int ?? 25
        shortBreakMinutes = d.object(forKey: "shortBreakMinutes") as? Int ?? 5
        longBreakMinutes = d.object(forKey: "longBreakMinutes") as? Int ?? 15
        cyclesBeforeLong = d.object(forKey: "cyclesBeforeLong") as? Int ?? 4
    }

    static func hex(from color: Color) -> String {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.systemBlue
        return String(format: "#%02X%02X%02X",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }

    func launch(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

}
