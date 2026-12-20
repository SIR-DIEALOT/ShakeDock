import SwiftUI
import AppKit

extension Notification.Name {
    static let shakeConfigChanged = Notification.Name("shakeConfigChanged")
}

// MARK: - Model

struct MenuEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case builtin, group, app, url, path, shortcut, keys }
    var id = UUID()
    var kind: Kind
    var value: String            // builtin id / group id / app path / url / file path / keystroke
    var title: String? = nil     // optional custom label (url, path, shortcut)
    var symbol: String? = nil    // optional custom SF Symbol (url, shortcut)
}

/// A second-level ring that opens from a slice of a main ring.
struct MenuGroup: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var symbol: String
    var entries: [MenuEntry]
}

/// An extra top-level ring, opened by shaking while holding a modifier and/or by its own hotkey.
struct MainRing: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var trigger: String          // "none", "option", "shift", "control", "command"
    var hotkey: Hotkey?
    var entries: [MenuEntry]
}

struct MenuConfig: Codable {
    var main: [MenuEntry]
    var groups: [MenuGroup]
    var rings: [MainRing]?
    var mainHotkey: Hotkey?
}

struct Described {
    var title: String
    var symbol: String
    var iconPath: String?
}

// MARK: - Built-in action catalog

struct BuiltinDef: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let category: String
    var isActive: (() -> Bool)? = nil
    /// Dynamic rings: items are produced when the ring is opened.
    var loader: ((RadialHost, @escaping ([RadialItem]) -> Void) -> Void)? = nil
    var run: (RadialHost) -> Void = { _ in }
}

enum Catalog {
    static let categories = ["Dynamic Rings", "Music", "Windows & Capture", "Files & Finder", "Utilities", "ShakeDock"]
    static let all: [BuiltinDef] = makeAll()
    static let byID: [String: BuiltinDef] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static func makeAll() -> [BuiltinDef] {
        var l: [BuiltinDef] = []
        func d(_ id: String, _ title: String, _ symbol: String, _ cat: String,
               active: (() -> Bool)? = nil, _ run: @escaping (RadialHost) -> Void) {
            l.append(BuiltinDef(id: id, title: title, symbol: symbol, category: cat, isActive: active, run: run))
        }
        func dyn(_ id: String, _ title: String, _ symbol: String, _ cat: String,
                 active: (() -> Bool)? = nil,
                 _ loader: @escaping (RadialHost, @escaping ([RadialItem]) -> Void) -> Void) {
            l.append(BuiltinDef(id: id, title: title, symbol: symbol, category: cat, isActive: active, loader: loader))
        }

        // Music (Apple Music)
        d("music.playpause", "Play / Pause", "playpause.fill", "Music") { _ in MusicApp.playPause() }
        d("music.next", "Next", "forward.fill", "Music") { _ in MusicApp.next() }
        d("music.previous", "Previous", "backward.fill", "Music") { _ in MusicApp.previous() }
        d("music.shuffle", "Shuffle", "shuffle", "Music") { _ in MusicApp.toggleShuffle() }
        d("music.repeat", "Repeat", "repeat", "Music") { _ in MusicApp.cycleRepeat() }
        d("music.replay", "Replay", "gobackward", "Music") { _ in MusicApp.replay() }
        d("music.reveal", "Show Song", "magnifyingglass", "Music") { _ in MusicApp.revealCurrentTrack() }
        d("music.open", "Open Music", "music.note", "Music") { _ in MusicApp.open() }

        // Windows & Capture
        d("sys.screenshot", "Screenshot (copy)", "camera.viewfinder", "Windows & Capture") { _ in SystemControls.screenshotToClipboard() }
        d("sys.screenshotFile", "Screenshot (save)", "camera.fill", "Windows & Capture") { _ in SystemControls.screenshotToDesktop() }
        d("sys.quitApp", "Quit Current App", "power", "Windows & Capture") { _ in SystemControls.quitFrontmostApp() }
        d("sys.forceQuit", "Force Quit", "xmark.octagon.fill", "Windows & Capture") { _ in SystemControls.forceQuitWindow() }

        // Files & Finder
        d("files.downloads", "Downloads", "arrow.down.circle.fill", "Files & Finder") { _ in SystemControls.open(path: "~/Downloads") }
        d("files.desktop", "Desktop Folder", "menubar.dock.rectangle", "Files & Finder") { _ in SystemControls.open(path: "~/Desktop") }
        d("files.documents", "Documents", "doc.text.fill", "Files & Finder") { _ in SystemControls.open(path: "~/Documents") }
        d("files.emptyTrash", "Empty Trash", "trash", "Files & Finder") { _ in SystemControls.emptyTrash() }

        // Utilities
        d("util.darkMode", "Dark Mode", "circle.lefthalf.filled", "Utilities") { _ in SystemControls.toggleDarkMode() }
        d("util.colorPicker", "Color Picker", "eyedropper", "Utilities") { _ in ColorTool.pick() }
        d("util.clearClipboard", "Clear Clipboard", "clipboard", "Utilities") { _ in SystemControls.clearClipboard() }
        dyn("util.pomodoro", "Pomodoro", "timer", "Dynamic Rings") { _, done in
            done(Pomodoro.shared.menuItems())
        }

        // Calculator, gestures
        d("util.calculator", "Calculator", "plusminus.circle.fill", "Utilities") { _ in CalculatorWindow.shared.show() }
        d("pomo.toggle", "Pomodoro Start / Pause", "timer", "Utilities") { _ in Pomodoro.shared.toggle() }
        d("app.openRing", "Open Ring", "circle.grid.cross", "ShakeDock") { _ in AppHost.shared.openRing() }

        // Auto clicker
        d("auto.toggle", "Auto Clicker: Start / Stop", "hand.tap.fill", "Utilities") { _ in AutoClicker.shared.toggle() }
        dyn("auto.menu", "Auto Clicker", "hand.tap.fill", "Utilities",
            active: { AutoClicker.shared.isRunning }) { host, done in
            done(AutoClicker.shared.ringItems(host: host))
        }

        // Selected text and text on screen
        dyn("sel.actions", "Selection Actions", "text.cursor", "Utilities",
            active: { !(AppHost.shared.selection ?? "").isEmpty }) { _, done in
            done(TextActions.items(for: AppHost.shared.selection))
        }

        // More dynamic rings
        dyn("dyn.downloads", "Recent Downloads", "arrow.down.circle", "Dynamic Rings") { _, done in
            DynamicSources.recentDownloads(done)
        }

        // ShakeDock
        d("app.tray", "Tray", "tray.fill", "ShakeDock") { host in host.openTray() }
        d("app.settings", "ShakeDock Settings", "gearshape.fill", "ShakeDock") { host in host.openSettings() }
        return l
    }
}

let symbolChoices = [
    "star.fill", "globe", "bolt.fill", "folder.fill", "doc.fill", "play.fill", "envelope.fill",
    "message.fill", "calendar", "cart.fill", "house.fill", "gamecontroller.fill", "book.fill",
    "terminal.fill", "paintbrush.fill", "camera.fill", "heart.fill", "briefcase.fill",
    "graduationcap.fill", "square.grid.2x2.fill", "wrench.and.screwdriver.fill", "music.note.list",
    "keyboard"
]

// MARK: - Store

final class ConfigStore: ObservableObject {
    static let shared = ConfigStore()
    static let maxPerRing = 10

    @Published var main: [MenuEntry] { didSet { save() } }
    @Published var groups: [MenuGroup] { didSet { save() } }
    @Published var rings: [MainRing] { didSet { save() } }
    @Published var mainHotkey: Hotkey? { didSet { save() } }

    private let key = "menuConfigV1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let cfg = try? JSONDecoder().decode(MenuConfig.self, from: data) {
            main = ConfigStore.pruned(cfg.main)
            groups = cfg.groups.map { g in
                var g = g
                g.entries = ConfigStore.pruned(g.entries)
                return g
            }
            rings = (cfg.rings ?? []).map { r in
                var r = r
                r.entries = ConfigStore.pruned(r.entries)
                return r
            }
            mainHotkey = cfg.mainHotkey
        } else {
            let cfg = ConfigStore.defaultConfig(useLegacyApps: true)
            main = cfg.main
            groups = cfg.groups
            rings = []
            mainHotkey = nil
        }
    }

    // Drops items whose action no longer exists (removed in an update).
    private static func pruned(_ list: [MenuEntry]) -> [MenuEntry] {
        // websites and Shortcuts are no longer supported, and neither are actions that were removed
        list.filter { !($0.kind == .shortcut) && !($0.kind == .url) && !($0.kind == .builtin && Catalog.byID[$0.value] == nil) }
    }

    private func save() {
        let cfg = MenuConfig(main: main, groups: groups, rings: rings, mainHotkey: mainHotkey)
        if let data = try? JSONEncoder().encode(cfg) { UserDefaults.standard.set(data, forKey: key) }
        NotificationCenter.default.post(name: .shakeConfigChanged, object: nil)
    }

    static func defaultConfig(useLegacyApps: Bool) -> MenuConfig {
        func b(_ id: String) -> MenuEntry { MenuEntry(kind: .builtin, value: id) }
        func g(_ id: String) -> MenuEntry { MenuEntry(kind: .group, value: id) }

        var appPaths = [
            "/System/Applications/Notes.app",
            "/System/Applications/Calendar.app",
            "/System/Applications/Utilities/Terminal.app",
            "/Applications/Safari.app"
        ].filter { FileManager.default.fileExists(atPath: $0) }
        if useLegacyApps, let old = UserDefaults.standard.stringArray(forKey: "appPaths") { appPaths = old }

        let groups = [
            MenuGroup(id: "apps", name: "Apps", symbol: "square.grid.2x2.fill",
                      entries: appPaths.prefix(maxPerRing).map { MenuEntry(kind: .app, value: $0) }),
            MenuGroup(id: "tools", name: "Tools", symbol: "wrench.and.screwdriver.fill",
                      entries: ["util.darkMode", "sys.screenshot", "util.colorPicker", "util.pomodoro", "util.calculator",
                                "auto.menu"].map(b)),
            MenuGroup(id: "music", name: "Music", symbol: "music.note.list",
                      entries: ["music.shuffle", "music.repeat", "music.replay", "music.reveal",
                                "music.open"].map(b)),
            MenuGroup(id: "files", name: "Files", symbol: "folder.fill",
                      entries: ["files.downloads", "files.desktop", "files.documents", "dyn.downloads",
                                "files.emptyTrash", "sys.forceQuit", "app.tray"].map(b))
        ]
        let main = [g("apps"), g("tools"), b("music.next"), b("sys.quitApp"), b("music.previous"),
                    g("music"), g("files"), b("sel.actions")]
        return MenuConfig(main: main, groups: groups, rings: [], mainHotkey: nil)
    }

    func resetToDefaults() {
        let cfg = ConfigStore.defaultConfig(useLegacyApps: false)
        main = cfg.main
        groups = cfg.groups
        rings = []
        mainHotkey = nil
    }

    // MARK: Which ring opens

    static func flag(for trigger: String) -> NSEvent.ModifierFlags? {
        switch trigger {
        case "option": return .option
        case "shift": return .shift
        case "control": return .control
        case "command": return .command
        default: return nil
        }
    }

    /// The ring to open for a shake, given the modifier keys held right now.
    func ringID(forFlags flags: NSEvent.ModifierFlags) -> String {
        let held = flags.intersection([.option, .shift, .control, .command])
        // a plain shake always opens the main ring
        for r in rings {
            if let f = ConfigStore.flag(for: r.trigger), f == held { return r.id }
        }
        return "main"
    }

    var hotkeyList: [(ringID: String, hotkey: Hotkey)] {
        var list: [(ringID: String, hotkey: Hotkey)] = []
        if let h = mainHotkey { list.append((ringID: "main", hotkey: h)) }
        for r in rings { if let h = r.hotkey { list.append((ringID: r.id, hotkey: h)) } }
        return list
    }

    func hotkey(for ring: String) -> Hotkey? {
        ring == "main" ? mainHotkey : rings.first { $0.id == ring }?.hotkey
    }

    func setHotkey(_ h: Hotkey?, for ring: String) {
        if ring == "main" { mainHotkey = h }
        else if let i = rings.firstIndex(where: { $0.id == ring }) { rings[i].hotkey = h }
    }

    // MARK: Editing helpers ("main", an extra ring id, or a group id identifies a ring)

    func entries(for ring: String) -> [MenuEntry] {
        if ring == "main" { return main }
        if let r = rings.first(where: { $0.id == ring }) { return r.entries }
        return groups.first { $0.id == ring }?.entries ?? []
    }

    func setEntries(_ list: [MenuEntry], for ring: String) {
        if ring == "main" {
            main = list
        } else if let i = rings.firstIndex(where: { $0.id == ring }) {
            rings[i].entries = list
        } else if let i = groups.firstIndex(where: { $0.id == ring }) {
            groups[i].entries = list
        }
    }

    func add(_ entry: MenuEntry, to ring: String) {
        var list = entries(for: ring)
        guard list.count < ConfigStore.maxPerRing else { return }
        list.append(entry)
        setEntries(list, for: ring)
    }

    func remove(id: UUID, from ring: String) {
        setEntries(entries(for: ring).filter { $0.id != id }, for: ring)
    }

    func move(ring: String, from: IndexSet, to: Int) {
        var list = entries(for: ring)
        list.move(fromOffsets: from, toOffset: to)
        setEntries(list, for: ring)
    }

    func delete(ring: String, at offsets: IndexSet) {
        var list = entries(for: ring)
        list.remove(atOffsets: offsets)
        setEntries(list, for: ring)
    }

    func addGroup(name: String) -> String {
        let id = UUID().uuidString
        groups.append(MenuGroup(id: id, name: name, symbol: "folder.fill", entries: []))
        return id
    }

    func deleteGroup(id: String) {
        main.removeAll { $0.kind == .group && $0.value == id }
        for i in rings.indices { rings[i].entries.removeAll { $0.kind == .group && $0.value == id } }
        groups.removeAll { $0.id == id }
    }

    func addRing(name: String) -> String {
        let id = UUID().uuidString
        let used = Set(rings.map { $0.trigger })
        let trigger = ["option", "shift", "control", "command"].first { !used.contains($0) } ?? "none"
        rings.append(MainRing(id: id, name: name, trigger: trigger, hotkey: nil, entries: []))
        return id
    }

    func deleteRing(id: String) {
        rings.removeAll { $0.id == id }
    }

    func ringExists(_ id: String) -> Bool { id == "main" || rings.contains { $0.id == id } }

    func describe(_ e: MenuEntry) -> Described {
        switch e.kind {
        case .builtin:
            if let d = Catalog.byID[e.value] { return Described(title: d.title, symbol: d.symbol, iconPath: nil) }
            return Described(title: "Unknown", symbol: "questionmark", iconPath: nil)
        case .group:
            let g = groups.first { $0.id == e.value }
            return Described(title: g?.name ?? "Group", symbol: g?.symbol ?? "folder.fill", iconPath: nil)
        case .app:
            let name = FileManager.default.displayName(atPath: e.value).replacingOccurrences(of: ".app", with: "")
            return Described(title: name, symbol: "app", iconPath: e.value)
        case .url:
            return Described(title: e.title ?? (URL(string: e.value)?.host ?? e.value),
                             symbol: e.symbol ?? "globe", iconPath: nil)
        case .path:
            let expanded = NSString(string: e.value).expandingTildeInPath
            return Described(title: e.title ?? (expanded as NSString).lastPathComponent,
                             symbol: "doc.fill", iconPath: expanded)
        case .shortcut:
            return Described(title: e.title ?? e.value, symbol: e.symbol ?? "bolt.fill", iconPath: nil)
        case .keys:
            let label = KeyPress.decode(e.value)?.label ?? "Keystroke"
            return Described(title: e.title ?? label, symbol: e.symbol ?? "keyboard", iconPath: nil)
        }
    }
}
