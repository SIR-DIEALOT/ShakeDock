import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

struct SettingsPage: Identifiable {
    let id: String
    let title: String
    let icon: String
    let color: Color
    let blurb: String
}

struct SettingsView: View {
    @ObservedObject var nav = SettingsNav.shared
    @ObservedObject var state = AppState.shared
    @Namespace private var selectionNS

    private let groups: [(title: String, pages: [SettingsPage])] = [
        ("Rings", [
            SettingsPage(id: "menu", title: "Menu", icon: "circle.grid.cross", color: .blue,
                         blurb: "Design your rings: drag items around the preview to rearrange them.")
        ]),
        ("Features", [
            SettingsPage(id: "shapes", title: "Shapes", icon: "scribble", color: .pink,
                         blurb: "Draw a shape with the pointer to trigger an action."),
            SettingsPage(id: "keys", title: "Keys", icon: "keyboard", color: .orange,
                         blurb: "Use keyboard keys as mouse clicks, per app."),
            SettingsPage(id: "autoclick", title: "Auto Clicker", icon: "hand.tap.fill", color: .purple,
                         blurb: "Click or hold the mouse button for you, every few seconds, in the app you're using."),
            SettingsPage(id: "focus", title: "Pomodoro", icon: "timer", color: .green,
                         blurb: "Focus and break lengths.")
        ]),
        ("Preferences", [
            SettingsPage(id: "look", title: "Look & Feel", icon: "paintpalette", color: .mint,
                         blurb: "Ring style, size, colors, sounds and the progress ring."),
            SettingsPage(id: "behavior", title: "Behavior", icon: "slider.horizontal.3", color: .gray,
                         blurb: "Shake, search, tray, clipboard and other everyday settings.")
        ])
    ]

    private var current: SettingsPage {
        groups.flatMap { $0.pages }.first { $0.id == nav.tab } ?? groups[0].pages[0]
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 214)
                .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            VStack(spacing: 0) {
                header
                Divider()
                content
                    .id(nav.tab)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 920, idealWidth: 1000, minHeight: 640, idealHeight: 760)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 32, height: 32)
                Text("ShakeDock").font(.system(size: 15, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title.uppercased())
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 3)
                            ForEach(group.pages) { page in
                                sidebarRow(page)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }
        }
    }

    private func sidebarRow(_ page: SettingsPage) -> some View {
        let selected = nav.tab == page.id
        return Button {
            withAnimation(Motion.spring(0.4)) { nav.tab = page.id }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: page.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7).fill(page.color.gradient))
                Text(page.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                ZStack {
                    if selected {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(page.color.opacity(0.16))
                            .matchedGeometryEffect(id: "sidebarSelection", in: selectionNS)
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: current.icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12).fill(current.color.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(current.title).font(.system(size: 22, weight: .bold))
                Text(current.blurb).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(LinearGradient(colors: [current.color.opacity(0.16), current.color.opacity(0.02)],
                                   startPoint: .leading, endPoint: .trailing))
    }

    @ViewBuilder
    private var content: some View {
        switch nav.tab {
        case "shapes": ShapesTab()
        case "keys": KeysTab()
        case "look": LookTab()
        case "behavior": BehaviorTab()
        case "autoclick": AutoClickerTab()
        case "focus": FocusTab()
        default: MenuEditorTab()
        }
    }
}

private let clearChoices: [(String, Int)] = [
    ("Never", 0), ("5 minutes", 5), ("15 minutes", 15), ("30 minutes", 30),
    ("1 hour", 60), ("6 hours", 360), ("1 day", 1440)
]

// MARK: - Look & Feel

struct LookTab: View {
    @ObservedObject var state = AppState.shared

    var body: some View {
        PageScroll {
            Card("Ring") {
                Picker("Style", selection: $state.ringStyle) {
                    Text("Glass").tag("glass")
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Size")
                    Slider(value: $state.ringScale, in: 0.8...1.3)
                    Text("\(Int(state.ringScale * 100))%").monospacedDigit().frame(width: 48, alignment: .trailing)
                }

                ColorPicker("Accent colour", selection: Binding(
                    get: { state.accentColor },
                    set: { state.accentHex = AppState.hex(from: $0) }), supportsOpacity: false)

                Button("Reset look") {
                    state.ringStyle = "glass"; state.ringScale = 1.0; state.accentHex = "#0A84FF"
                }
            }

            Card("Progress ring") {
                Picker("Around the menu", selection: $state.progressMode) {
                    Text("Both (song + Pomodoro)").tag("both")
                    Text("Auto (Pomodoro if running, else song)").tag("auto")
                    Text("Pomodoro only").tag("pomodoro")
                    Text("Song only").tag("song")
                    Text("Off").tag("off")
                }
                Text("A thin arc around the whole menu fills as the Pomodoro phase or the song progresses. With both on, the outer arc is the Pomodoro (orange for focus, green for breaks).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Animation") {
                Picker("Motion", selection: $state.animationStyle) {
                    Text("Off").tag("off")
                    Text("Subtle").tag("subtle")
                    Text("Normal").tag("normal")
                    Text("Playful").tag("playful")
                }
                .pickerStyle(.segmented)
                Text("How much an item grows when you point at it. Nothing bounces, and it follows macOS Reduce Motion. It also follows macOS Reduce Motion.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Feedback") {
                Toggle("Sounds when hovering and choosing", isOn: $state.soundsOn)
                Toggle("Song-change popup (top-right corner)", isOn: $state.songPopup)
            }
        }
    }
}

// MARK: - Behavior

struct BehaviorTab: View {
    @ObservedObject var state = AppState.shared
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)

    var body: some View {
        PageScroll {
            Card("Shake") {
                HStack {
                    Text("Sensitivity")
                    Slider(value: $state.sensitivity, in: 1...5, step: 1)
                }
                Text("Higher = opens with a gentler shake.").font(.caption).foregroundStyle(.secondary)
                Toggle("Flick to select (otherwise click)", isOn: $state.flickSelect)
            }

            Card("Search") {
                Toggle("Type to search when the ring is open", isOn: $state.typeToSearch)
                Text("Just start typing: actions, apps and files appear as a ring. Return opens the top match, Esc backs out.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Don't open the ring in these apps") {
                if state.excluded.isEmpty {
                    Text("None. Handy for games, Figma, video editors...").foregroundStyle(.secondary)
                }
                ForEach(state.excluded) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Button { state.excluded.removeAll { $0.bundleID == app.bundleID } } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.plain).foregroundStyle(.red)
                    }
                }
                Button("Add App…") { addExcluded() }
                Text("Hotkeys still work inside excluded apps.").font(.caption).foregroundStyle(.secondary)
            }

            Card("Tray") {
                Toggle("Remove from tray after dragging out", isOn: $state.removeAfterDragOut)
                Picker("Auto-clear tray items after", selection: $state.trayAutoClearMinutes) {
                    ForEach(clearChoices, id: \.1) { Text($0.0).tag($0.1) }
                }
                Text("The tray keeps temporary copies. Your original files are never deleted.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Calculator") {
                Picker("Angles", selection: $state.angleDegrees) {
                    Text("Degrees").tag(true)
                    Text("Radians").tag(false)
                }
                .pickerStyle(.segmented)
                Text("Type maths in the ring's search, for example sqrt(144), cbrt(27), 2^10, 15% of 80, sin(30), 5!. The answer appears as the top result and Return copies it. Calculator is also available as a ring item.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Apple Music search") {
                Toggle("Search my Apple Music library from the ring", isOn: $state.musicSearch)
                Text("Type a few letters of a song, artist or album while Music is open, or start with \"play\" (for example play blinding lights) to search it even if Music is closed. Return plays the song. \"Play album\" and \"Play all by\" queue the rest.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Selected text") {
                Toggle("Read the text I've selected when the ring opens", isOn: $state.selectionActions)
                Toggle("If an app doesn't allow that, read it by copying (off by default: it briefly uses ⌘C and your clipboard)", isOn: $state.selectionByCopy)
                Text("Select text in any app, then shake: the \"Selection Actions\" item shows a green ring when text was found.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Colour picker") {
                Picker("Copy colours as", selection: $state.colorFormat) {
                    Text("Hex (#FF8800)").tag("hex")
                    Text("RGB (rgb(255, 136, 0))").tag("rgb")
                }
            }

            Card("General") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { on in
                        guard on != (SMAppService.mainApp.status == .enabled) else { return }
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            // macOS refused (for example the app isn't in Applications): put the switch back and say why
                            launchAtLogin = (SMAppService.mainApp.status == .enabled)
                            ToastCenter.shared.show(title: "Couldn't change Launch at login",
                                                    subtitle: error.localizedDescription,
                                                    symbol: "exclamationmark.triangle.fill", duration: 4)
                        }
                    }
                    .onAppear { launchAtLogin = (SMAppService.mainApp.status == .enabled) }
                Toggle("Check for updates automatically", isOn: $state.autoUpdate)
                    .disabled(!Updater.shared.isConfigured)
                HStack {
                    Text("Version \(Updater.currentVersion)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check for Updates…") { Updater.shared.check(userInitiated: true) }
                }
            }
        }
    }

    private func addExcluded() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier,
                  !state.excluded.contains(where: { $0.bundleID == id }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            state.excluded.append(ExcludedApp(bundleID: id, name: name))
        }
    }
}

// MARK: - Pomodoro

struct FocusTab: View {
    @ObservedObject var state = AppState.shared
    @ObservedObject var timer = Pomodoro.shared

    var body: some View {
        PageScroll {
            Card("Timer") {
                Stepper("Focus: \(state.workMinutes) min", value: $state.workMinutes, in: 1...120)
                Stepper("Short break: \(state.shortBreakMinutes) min", value: $state.shortBreakMinutes, in: 1...60)
                Stepper("Long break: \(state.longBreakMinutes) min", value: $state.longBreakMinutes, in: 1...90)
                Stepper("Long break after \(state.cyclesBeforeLong) sessions", value: $state.cyclesBeforeLong, in: 2...10)
                Text("Start it from the ring (Tools → Pomodoro). The time left shows in your menu bar, and you get a sound and a popup when a phase ends.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Right now") {
                HStack {
                    Text(timer.phase == .idle ? "Not running" : "\(timer.statusTitle)   ·   \(timer.completedWork) done")
                    Spacer()
                    if timer.phase == .idle {
                        Button("Start") { timer.start() }
                    } else {
                        Button(timer.running ? "Pause" : "Resume") { timer.running ? timer.pause() : timer.resume() }
                        Button("Skip") { timer.skip() }
                        Button("Stop") { timer.stopAndReset() }
                    }
                }
            }
        }
    }
}

// MARK: - Menu editor

enum CustomKind: String, Identifiable {
    case keys
    var id: String { rawValue }
}

struct HotkeyEditor: View {
    @Binding var hotkey: Hotkey?

    private func flag(_ kp: WritableKeyPath<Hotkey, Bool>) -> Binding<Bool> {
        Binding(get: { hotkey?[keyPath: kp] ?? false }, set: { hotkey?[keyPath: kp] = $0 })
    }

    var body: some View {
        HStack(spacing: 6) {
            Toggle("Hotkey", isOn: Binding(get: { hotkey != nil }, set: { hotkey = $0 ? Hotkey() : nil }))
            if hotkey != nil {
                Toggle("⌃", isOn: flag(\.control)).toggleStyle(.button)
                Toggle("⌥", isOn: flag(\.option)).toggleStyle(.button)
                Toggle("⇧", isOn: flag(\.shift)).toggleStyle(.button)
                Toggle("⌘", isOn: flag(\.command)).toggleStyle(.button)
                Picker("", selection: Binding(get: { hotkey?.key ?? "Space" }, set: { hotkey?.key = $0 })) {
                    ForEach(HotkeyKeys.names, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 90)
            }
        }
    }
}

struct MenuEditorTab: View {
    @ObservedObject var store = ConfigStore.shared
    @ObservedObject var nav = SettingsNav.shared
    @State private var customKind: CustomKind?
    @State private var confirmReset = false
    @State private var selectedID: UUID?
    @State private var undo: [MenuEntry]?

    private var ring: String {
        get { nav.ring }
        nonmutating set { nav.ring = newValue }
    }
    private var entries: [MenuEntry] { store.entries(for: ring) }
    private var isGroup: Bool { store.groups.contains { $0.id == ring } }
    private var isExtraRing: Bool { store.rings.contains { $0.id == ring } }
    private var full: Bool { entries.count >= ConfigStore.maxPerRing }

    private func groupBinding<T>(_ id: String, _ kp: WritableKeyPath<MenuGroup, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { store.groups.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { v in
                if let i = store.groups.firstIndex(where: { $0.id == id }) { store.groups[i][keyPath: kp] = v }
            })
    }

    private func ringBinding<T>(_ id: String, _ kp: WritableKeyPath<MainRing, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { store.rings.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { v in
                if let i = store.rings.firstIndex(where: { $0.id == id }) { store.rings[i][keyPath: kp] = v }
            })
    }

    private func addEntry(_ e: MenuEntry) {
        guard !full else { return }
        undo = entries
        store.add(e, to: ring)
        selectedID = e.id
    }

    var body: some View {
        PageScroll {
            Card("Choose a ring") {
                HStack {
                    Picker("Editing", selection: $nav.ring) {
                        Text("Main ring").tag("main")
                        ForEach(store.rings) { r in Text("Ring: \(r.name)").tag(r.id) }
                        ForEach(store.groups) { g in Text("Group: \(g.name)").tag(g.id) }
                    }
                    .frame(maxWidth: 320)
                    Button("New Ring") { ring = store.addRing(name: "New Ring") }
                    Button("New Group") { ring = store.addGroup(name: "New Group") }
                    if isGroup || isExtraRing {
                        Button("Delete") {
                            let id = ring
                            ring = "main"
                            if store.rings.contains(where: { $0.id == id }) { store.deleteRing(id: id) }
                            else { store.deleteGroup(id: id) }
                        }
                    }
                    Spacer()
                }

                if ring == "main" {
                    Text("Shaking with no modifier key opens this ring.").font(.caption).foregroundStyle(.secondary)
                    HotkeyEditor(hotkey: Binding(get: { store.hotkey(for: "main") }, set: { store.setHotkey($0, for: "main") }))
                } else if isExtraRing {
                    HStack {
                        TextField("Ring name", text: ringBinding(ring, \.name, fallback: ""))
                            .textFieldStyle(.roundedBorder)
                        Picker("Shake with", selection: ringBinding(ring, \.trigger, fallback: "none")) {
                            Text("No shake trigger").tag("none")
                            Text("⌥ Option").tag("option")
                            Text("⇧ Shift").tag("shift")
                            Text("⌃ Control").tag("control")
                            Text("⌘ Command").tag("command")
                        }
                        .frame(width: 240)
                    }
                    HotkeyEditor(hotkey: Binding(get: { store.hotkey(for: ring) }, set: { store.setHotkey($0, for: ring) }))
                } else if isGroup {
                    HStack {
                        TextField("Group name", text: groupBinding(ring, \.name, fallback: ""))
                            .textFieldStyle(.roundedBorder)
                        Picker("Icon", selection: groupBinding(ring, \.symbol, fallback: "folder.fill")) {
                            ForEach(symbolChoices, id: \.self) { s in Label(s, systemImage: s).tag(s) }
                        }
                        .frame(width: 220)
                    }
                }
            }

            Card("Ring preview") {
                HStack(alignment: .top, spacing: 16) {
                    RingPreviewEditor(ring: ring, selectedID: $selectedID, undo: $undo)
                        .frame(width: 380, height: 380)
                    inspector
                        .frame(width: 200, alignment: .topLeading)
                }
                HStack(spacing: 10) {
                    addMenu
                    Text("\(entries.count) of \(ConfigStore.maxPerRing) items")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let saved = undo {
                        Button("Undo") {
                            store.setEntries(saved, for: ring)
                            undo = nil
                            selectedID = nil
                        }
                    }
                    Button("Reset All to Defaults") { confirmReset = true }
                }
            }
        }
        .onChange(of: nav.ring) { _ in
            selectedID = nil
            undo = nil
        }
        .sheet(item: $customKind) { kind in
            CustomItemSheet(kind: kind) { entry in addEntry(entry) }
        }
        .confirmationDialog("Reset every ring and group to the defaults?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                ring = "main"
                selectedID = nil
                undo = nil
                store.resetToDefaults()
            }
        }
    }

    // MARK: Selected item

    private func kindLabel(_ e: MenuEntry) -> String {
        switch e.kind {
        case .builtin: return Catalog.byID[e.value]?.loader != nil ? "Dynamic ring" : "Action"
        case .group: return "Group"
        case .app: return "App"
        case .url: return "Website"
        case .path: return "Folder or file"
        case .shortcut: return "Shortcut"
        case .keys: return "Keystroke"
        }
    }

    @ViewBuilder
    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let id = selectedID, let idx = entries.firstIndex(where: { $0.id == id }) {
                let e = entries[idx]
                let d = store.describe(e)
                HStack(spacing: 10) {
                    if let path = d.iconPath {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 30, height: 30)
                    } else {
                        Image(systemName: d.symbol).font(.system(size: 18)).frame(width: 30, height: 30)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.title).font(.headline).lineLimit(2)
                        Text(kindLabel(e)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Position \(idx + 1) of \(entries.count)").font(.caption).foregroundStyle(.secondary)

                HStack {
                    Button("◀ Earlier") {
                        undo = entries
                        store.move(ring: ring, from: IndexSet(integer: idx), to: max(idx - 1, 0))
                    }
                    .disabled(idx == 0)
                    Button("Later ▶") {
                        undo = entries
                        store.move(ring: ring, from: IndexSet(integer: idx), to: min(idx + 2, entries.count))
                    }
                    .disabled(idx >= entries.count - 1)
                }
                if e.kind == .group {
                    Button("Edit this group") { ring = e.value }
                }
                Button("Remove from ring", role: .destructive) {
                    undo = entries
                    store.remove(id: e.id, from: ring)
                    selectedID = nil
                }
            } else {
                Text("How to edit")
                    .font(.headline)
                Group {
                    Text("• Click an item to select it.")
                    Text("• Drag it to another spot to rearrange.")
                    Text("• Drag it outside the ring to remove it.")
                    Text("• Use Add… to put something new on the ring.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Adding

    private var addMenu: some View {
        Menu("Add to ring…") {
            ForEach(Catalog.categories, id: \.self) { cat in
                let defs = Catalog.all.filter { $0.category == cat }
                if !defs.isEmpty {
                    Menu(cat) {
                        ForEach(defs) { def in
                            Button { addEntry(MenuEntry(kind: .builtin, value: def.id)) } label: {
                                Label(def.title, systemImage: def.symbol)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("App…") { for p in pickAppPaths() { addEntry(MenuEntry(kind: .app, value: p)) } }
            Button("Folder or File…") { for p in pickFilePaths() { addEntry(MenuEntry(kind: .path, value: p)) } }
            Button("Keystroke…") { customKind = .keys }
            if !isGroup {
                Divider()
                Menu("Group") {
                    ForEach(store.groups) { g in
                        Button(g.name) { addEntry(MenuEntry(kind: .group, value: g.id)) }
                    }
                }
            }
        }
        .disabled(full)
        .fixedSize()
    }
}

struct EntryRow: View {
    let entry: MenuEntry
    @ObservedObject var store: ConfigStore
    let onRemove: () -> Void

    private var kindLabel: String {
        switch entry.kind {
        case .builtin: return Catalog.byID[entry.value]?.loader != nil ? "Dynamic ring" : "Action"
        case .group: return "Group"
        case .app: return "App"
        case .url: return "Website"
        case .path: return "Folder / File"
        case .shortcut: return "Shortcut"
        case .keys: return "Keystroke"
        }
    }

    var body: some View {
        let d = store.describe(entry)
        HStack(spacing: 10) {
            if let path = d.iconPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 22, height: 22)
            } else {
                Image(systemName: d.symbol).frame(width: 22, height: 22)
            }
            Text(d.title)
            Spacer()
            Text(kindLabel).font(.caption).foregroundStyle(.secondary)
            Button(action: onRemove) { Image(systemName: "minus.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.red)
        }
        .padding(.vertical, 2)
    }
}

struct CustomItemSheet: View {
    let kind: CustomKind
    let onAdd: (MenuEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var title = ""
    @State private var symbol = "star.fill"
    @State private var hk = Hotkey(key: "T", command: true, option: false, control: false, shift: false)

    private var heading: String {
        switch kind {
        case .keys: return "Add a keystroke"
        }
    }

    private var canAdd: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading).font(.headline)

            if kind == .keys {
                Text("Sends this shortcut to the app you're in when you pick it from the ring.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Toggle("⌃", isOn: $hk.control).toggleStyle(.button)
                    Toggle("⌥", isOn: $hk.option).toggleStyle(.button)
                    Toggle("⇧", isOn: $hk.shift).toggleStyle(.button)
                    Toggle("⌘", isOn: $hk.command).toggleStyle(.button)
                    Picker("", selection: $hk.key) {
                        ForEach(HotkeyKeys.names, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 100)
                }
            }

            TextField(kind == .keys ? "Label (for example: New Tab)" : "Label (optional)", text: $title)
            Picker("Icon", selection: $symbol) {
                ForEach(symbolChoices, id: \.self) { s in Label(s, systemImage: s).tag(s) }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") {
                    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    switch kind {
                    case .keys:
                        onAdd(MenuEntry(kind: .keys, value: KeyPress.encode(hk), title: t, symbol: symbol))
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { if kind == .keys { symbol = "keyboard" } }
    }
}
