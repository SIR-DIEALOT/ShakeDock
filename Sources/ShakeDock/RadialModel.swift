import SwiftUI
import AppKit

struct RadialHost {
    var close: () -> Void
    var openTray: () -> Void
    var openSettings: () -> Void
}

struct RadialItem: Identifiable {
    let id = UUID()
    var title: String
    var symbol: String = ""
    var badge: String? = nil        // short text shown in the bubble instead of an icon (e.g. a time)
    var thumb: NSImage? = nil       // small picture shown in the bubble (clipboard images)
    var appPath: String? = nil      // when set, its file icon is shown instead of the symbol
    var active: Bool = false
    var submenu: [RadialItem]? = nil
    /// Dynamic ring: called when the item is chosen; fills the next ring with live content.
    var loader: ((@escaping ([RadialItem]) -> Void) -> Void)? = nil
    var action: (() -> Void)? = nil
    /// Used by Option+Return in the ring's search (for example: open in the other place).
    var altAction: (() -> Void)? = nil
    var altLabel: String? = nil
    /// Destructive items are never picked by flicking past them; they need a real click (or Return).
    var needsClick: Bool = false
}

struct RadialLevel {
    let id = UUID()
    var title: String
    var items: [RadialItem]
}

final class RadialModel: ObservableObject {
    @Published var levels: [RadialLevel] = []
    /// nil = nothing hovered, -1 = centre disc, 0... = slice index
    @Published var hover: Int? = nil
    /// What the user has typed (type-to-search).
    @Published var query = ""

    let host: RadialHost
    let ringName: String?
    private let scale: CGFloat
    private let ringID: String
    private var openedAt = Date()
    private var armed = false
    private var searchLevelID: UUID?
    private var quickHits: [SearchHit] = []
    private var fileHits: [SearchHit] = []
    private var fileWork: DispatchWorkItem?
    private var musicHits: [SearchHit] = []
    private var musicWork: DispatchWorkItem?
    private var lastMouse: NSPoint = .zero
    /// After the search results change, ignore hover until the pointer actually moves, so Return opens
    /// the result that is advertised and a click can't land on something that just shuffled under the pointer.
    private var hoverFrozenAt: NSPoint?

    private static let needsClickIDs: Set<String> = ["sys.quitApp", "sys.forceQuit", "files.emptyTrash", "util.clearClipboard"]

    private var innerRadius: CGFloat { 52 * scale }     // centre dead zone
    private var flickRadius: CGFloat { 100 * scale }    // crossing this selects (when flick is on)
    private var farRadius: CGFloat { 330 * scale }      // wandering this far closes the menu

    var items: [RadialItem] { levels.last?.items ?? [] }
    var isSub: Bool { levels.count > 1 }
    var levelTitle: String { levels.last?.title ?? "" }
    var isSearching: Bool { searchLevelID != nil }
    /// Title of the best match, shown as "return to open".
    var searchTop: String? { isSearching ? items.first?.title : nil }
    /// Shown while searching when the top result can also be opened another way (Option+Return).
    var altHint: String? { isSearching ? items.first?.altLabel : nil }

    init(host: RadialHost, ringID: String, scale: CGFloat) {
        self.host = host
        self.scale = scale
        self.ringID = ringID
        self.ringName = ConfigStore.shared.rings.first { $0.id == ringID }?.name
        self.levels = [RadialLevel(title: "", items: RadialModel.rootItems(ringID: ringID, host: host))]
    }

    // MARK: Building a ring from the user's layout

    /// A ring's items, plus a "Tray" option at the end whenever something is waiting in the tray.
    static func rootItems(ringID: String, host: RadialHost) -> [RadialItem] {
        let entries = ConfigStore.shared.entries(for: ringID)
        var items = buildRing(entries, host: host)
        let count = TrayStore.shared.items.count
        let hasTrayItem = entries.contains { $0.kind == .builtin && $0.value == "app.tray" }
        if count > 0 && !hasTrayItem {
            items.append(RadialItem(title: "Tray (\(count))", symbol: "tray.full.fill", active: true,
                                    action: { host.openTray() }))
        }
        return items
    }

    private static func placeholder(_ host: RadialHost, _ text: String = "Add items in Settings") -> RadialItem {
        RadialItem(title: text, symbol: "plus", action: { host.openSettings() })
    }

    static func buildRing(_ entries: [MenuEntry], host: RadialHost) -> [RadialItem] {
        let built = entries.prefix(ConfigStore.maxPerRing).compactMap { buildItem($0, host: host) }
        return built.isEmpty ? [placeholder(host)] : Array(built)
    }

    static func buildItem(_ e: MenuEntry, host: RadialHost) -> RadialItem? {
        let store = ConfigStore.shared
        let d = store.describe(e)
        switch e.kind {
        case .group:
            guard let g = store.groups.first(where: { $0.id == e.value }) else { return nil }
            let inner = g.entries.filter { $0.kind != .group }
            return RadialItem(title: g.name, symbol: g.symbol, submenu: buildRing(inner, host: host))
        case .builtin:
            guard let def = Catalog.byID[e.value] else { return nil }
            if let ld = def.loader {
                return RadialItem(title: def.title, symbol: def.symbol, active: def.isActive?() ?? false,
                                  loader: { done in ld(host, done) })
            }
            return RadialItem(title: def.title, symbol: def.symbol, active: def.isActive?() ?? false,
                              action: { def.run(host) }, needsClick: needsClickIDs.contains(def.id))
        case .app:
            return RadialItem(title: d.title, appPath: e.value, action: { AppState.shared.launch(e.value) })
        case .url:
            return nil          // websites are no longer supported
        case .path:
            let target = e.value
            return RadialItem(title: d.title, symbol: d.symbol, appPath: d.iconPath,
                              action: { SystemControls.open(path: target) })
        case .shortcut:
            return nil          // Apple Shortcuts support was removed
        case .keys:
            guard let hk = KeyPress.decode(e.value) else { return nil }
            return RadialItem(title: d.title, symbol: d.symbol, action: { KeyPress.send(hk) })
        }
    }

    // MARK: Pointer tracking (called ~90x/sec while the menu is open)

    private func feedback(_ name: String) {
        if AppState.shared.soundsOn { NSSound(named: name)?.play() }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    func update(mouse: NSPoint, center: NSPoint) {
        let dx = mouse.x - center.x
        let dy = mouse.y - center.y
        let dist = hypot(dx, dy)

        if dist > farRadius { host.close(); return }
        lastMouse = mouse
        if let frozen = hoverFrozenAt {
            if hypot(mouse.x - frozen.x, mouse.y - frozen.y) < 8 { return }
            hoverFrozenAt = nil
        }

        if dist < innerRadius {
            if hover != -1 { hover = -1; feedback("Tink") }
            if Date().timeIntervalSince(openedAt) > 0.25 { armed = true }
            return
        }

        let n = items.count
        guard n > 0 else { return }
        var angle = atan2(Double(dx), Double(dy)) * 180 / .pi   // 0 = up, clockwise
        if angle < 0 { angle += 360 }
        let step = 360.0 / Double(n)
        let index = Int((angle + step / 2) / step) % n

        if hover != index { hover = index; feedback("Tink") }

        if AppState.shared.flickSelect && armed && dist > flickRadius && !items[index].needsClick {
            armed = false
            choose(index)
        }
    }

    func click() {
        guard let h = hover else { host.close(); return }
        if h == -1 { centerAction() } else if h < items.count { choose(h) }
    }

    private func choose(_ index: Int) {
        guard index >= 0, index < items.count else { return }
        let item = items[index]

        if item.submenu != nil || item.loader != nil {
            let level = RadialLevel(title: item.title,
                                    items: item.submenu ?? [RadialItem(title: "Loading…", symbol: "ellipsis")])
            levels.append(level)
            hover = nil
            armed = false          // must return to the centre before the next flick
            openedAt = Date()

            if let loader = item.loader {
                let token = level.id
                loader { [weak self] result in
                    DispatchQueue.main.async {
                        guard let self = self, let i = self.levels.firstIndex(where: { $0.id == token }) else { return }
                        self.levels[i].items = result.isEmpty
                            ? [RadialItem(title: "Nothing here yet", symbol: "tray")]
                            : Array(result.prefix(ConfigStore.maxPerRing))
                    }
                }
            }
        } else {
            feedback("Pop")
            item.action?()
            host.close()
        }
    }

    // MARK: Type to search

    /// Returns true when the key was used (so it doesn't reach any other app).
    func handleKey(_ event: NSEvent) -> Bool {
        guard AppState.shared.typeToSearch else { return false }

        // ⌘V pastes into the search box
        if event.modifierFlags.intersection([.command, .control, .option]) == [.command],
           event.charactersIgnoringModifiers?.lowercased() == "v" {
            if let pasted = NSPasteboard.general.string(forType: .string) {
                let line = pasted.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
                let clean = String(line.trimmingCharacters(in: .whitespaces).prefix(200))
                if !clean.isEmpty { query += clean; runSearch() }
            }
            return true
        }
        if !event.modifierFlags.intersection([.command, .control]).isEmpty { return false }

        switch event.keyCode {
        case 53:                                   // Esc
            if isSearching { endSearch() } else { host.close() }
            return true
        case 36, 76:                               // Return (Option+Return = the other way)
            if isSearching {
                openSearchSelection(alternate: event.modifierFlags.contains(.option))
            } else if let h = hover, h >= 0 {
                choose(h)
            }
            return true
        case 123, 124, 125, 126:                   // arrow keys move around the ring (keyboard-only use)
            moveSelection(forward: event.keyCode == 124 || event.keyCode == 125)
            return true
        case 51:                                   // Delete
            guard isSearching else { return true }
            query.removeLast()
            if query.isEmpty { endSearch() } else { runSearch() }
            return true
        default:
            break
        }

        // `characters` (not "ignoring modifiers") so Option-composed letters such as é or ø can be typed
        guard let chars = event.characters, !chars.isEmpty else { return false }
        let printable = chars.unicodeScalars.allSatisfy {
            $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value)
        }
        guard printable else { return true }       // arrows, function keys: swallow
        if query.isEmpty && chars == " " { return true }
        query += chars
        runSearch()
        return true
    }

    private func moveSelection(forward: Bool) {
        let n = items.count
        guard n > 0 else { return }
        let current = (hover ?? -1) >= 0 ? (hover ?? 0) : (forward ? -1 : 0)
        let next = ((current + (forward ? 1 : -1)) % n + n) % n
        hover = next
        hoverFrozenAt = lastMouse            // the pointer must move before it takes over again
        feedback("Tink")
    }

    private func runSearch() {
        quickHits = SearchIndex.quick(query: query, host: host)
        fileHits = []
        musicHits = []
        if searchLevelID == nil {
            let level = RadialLevel(title: "Search", items: [])
            searchLevelID = level.id
            levels.append(level)
            hover = nil
            armed = false
            openedAt = Date()
        }
        refreshSearchLevel()

        fileWork?.cancel()
        let q = query
        let work = DispatchWorkItem { [weak self] in
            SearchIndex.files(query: q) { hits in
                DispatchQueue.main.async {
                    guard let self = self, self.query == q, self.searchLevelID != nil else { return }
                    self.fileHits = hits
                    self.refreshSearchLevel()
                }
            }
        }
        fileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)

        // Apple Music library (songs, plus "play album" and "play all by artist")
        musicWork?.cancel()
        if let m = MusicLibrary.musicQuery(from: q) {
            let musicJob = DispatchWorkItem { [weak self] in
                MusicLibrary.search(m.text, allowLaunch: m.explicit) { tracks in
                    DispatchQueue.main.async {
                        guard let self = self, self.query == q, self.searchLevelID != nil else { return }
                        self.musicHits = MusicLibrary.hits(tracks: tracks, query: m.text, explicit: m.explicit)
                        self.refreshSearchLevel()
                    }
                }
            }
            musicWork = musicJob
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: musicJob)
        }
    }

    private func refreshSearchLevel() {
        guard let id = searchLevelID, let i = levels.firstIndex(where: { $0.id == id }) else { return }
        let all = (quickHits + fileHits + musicHits).sorted { a, b in
            a.score != b.score ? a.score > b.score : a.rank < b.rank
        }
        let items = Array(all.prefix(ConfigStore.maxPerRing).map { $0.item })
        levels[i].items = items.isEmpty ? [RadialItem(title: "No matches", symbol: "magnifyingglass")] : items
        hover = nil
        hoverFrozenAt = lastMouse
    }

    func endSearch() {
        fileWork?.cancel()
        musicWork?.cancel()
        musicHits = []
        if let id = searchLevelID { levels.removeAll { $0.id == id } }
        searchLevelID = nil
        query = ""
        quickHits = []
        fileHits = []
        hover = -1
        armed = false
        openedAt = Date()
    }

    private func openSearchSelection(alternate: Bool = false) {
        guard isSearching, let first = items.first, first.title != "No matches" else { return }
        let index = min((hover ?? -1) >= 0 ? (hover ?? 0) : 0, items.count - 1)
        if alternate, let alt = items[index].altAction {
            feedback("Pop")
            alt()
            host.close()
            return
        }
        choose(index)
    }

    // MARK: Selection actions

    /// Re-reads the ring's items (for example after the selected text has been read).
    func refreshRoot() {
        guard levels.count == 1 else { return }
        levels[0].items = RadialModel.rootItems(ringID: ringID, host: host)
    }

    private func centerAction() {
        if let id = searchLevelID, levels.last?.id == id {
            endSearch()
        } else if isSub {
            levels.removeLast()
            hover = -1
            armed = false
            openedAt = Date()
        } else {
            MusicApp.playPause()
            host.close()
        }
    }
}
