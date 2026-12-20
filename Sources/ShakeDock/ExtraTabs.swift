import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Lets one tab ask another to switch (for example, jump to a ring in Menu).
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var tab = "menu"
    @Published var ring = "main"
}

func runningAppChoices(excluding: Set<String> = []) -> [(id: String, name: String)] {
    NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular }
        .compactMap { app -> (id: String, name: String)? in
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, !excluding.contains(id) else { return nil }
            return (id: id, name: app.localizedName ?? id)
        }
        .sorted { $0.name.lowercased() < $1.name.lowercased() }
}

func chooseAppBundle() -> (id: String, name: String)? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.prompt = "Choose"
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return nil }
    let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    return (id: id, name: name)
}

private func appIcon(_ bundleID: String) -> NSImage {
    if bundleID == "*" { return NSImage(systemSymbolName: "globe", accessibilityDescription: nil) ?? NSImage() }
    if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        return NSWorkspace.shared.icon(forFile: u.path)
    }
    return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
}

// MARK: - Keyboard as mouse

struct KeysTab: View {
    @ObservedObject var km = KeyMouse.shared

    private var statusText: String {
        if !km.enabled { return "Off" }
        if km.rules.isEmpty { return "On, but no rules yet" }
        return km.isActive ? "Active" : "Waiting for permission…"
    }

    var body: some View {
        PageScroll {
            Card("Keyboard as mouse") {
                Toggle("Turn keys into mouse clicks", isOn: $km.enabled)
                Text("Pick an app and a key. While you're in that app, pressing the key clicks at the pointer: right-click, left-click, double-click or middle-click. Hold the key to hold the button down, so you can drag with the trackpad.")
                    .font(.caption).foregroundStyle(.secondary)

                HStack {
                    Circle().fill(km.isActive ? Color.green : Color.orange).frame(width: 9, height: 9)
                    Text(statusText)
                }
                if km.enabled && !km.accessibilityOK {
                    Button("Allow Accessibility…") { KeyMouse.requestAccessibility() }
                }
                if km.enabled && !km.inputMonitoringOK {
                    Button("Allow Input Monitoring…") { KeyMouse.requestInputMonitoring() }
                }
            }

            Card("Rules") {
                if km.rules.isEmpty { Text("No rules yet.").foregroundStyle(.secondary) }
                ForEach(km.rules) { rule in KeyRuleRow(rule: rule) }

                Menu("Add Rule…") {
                    Button("Any app") { km.addRule(bundleID: "*", name: "Any app") }
                    Divider()
                    ForEach(runningAppChoices(), id: \.id) { app in
                        Button(app.name) { km.addRule(bundleID: app.id, name: app.name) }
                    }
                    Divider()
                    Button("Choose App…") {
                        if let app = chooseAppBundle() { km.addRule(bundleID: app.id, name: app.name) }
                    }
                }
                .fixedSize()
                Text("Tip: avoid plain letters, they'd stop you typing in that app. A modifier combo such as ⌥ + . or a function key works well. App-specific rules win over \"Any app\" rules.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct KeyRuleRow: View {
    let rule: KeyRule
    @ObservedObject var km = KeyMouse.shared

    private func bind<T>(_ kp: WritableKeyPath<KeyRule, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { km.rules.first { $0.id == rule.id }?[keyPath: kp] ?? fallback },
            set: { v in
                if let i = km.rules.firstIndex(where: { $0.id == rule.id }) { km.rules[i][keyPath: kp] = v }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(nsImage: appIcon(rule.bundleID)).resizable().frame(width: 20, height: 20)
                Text(rule.name).font(.headline)
                Spacer()
                Button { km.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.red)
            }
            HStack(spacing: 6) {
                Text("Press").frame(width: 44, alignment: .leading)
                Toggle("⌃", isOn: bind(\.control, false)).toggleStyle(.button)
                Toggle("⌥", isOn: bind(\.option, false)).toggleStyle(.button)
                Toggle("⇧", isOn: bind(\.shift, false)).toggleStyle(.button)
                Toggle("⌘", isOn: bind(\.command, false)).toggleStyle(.button)
                Picker("", selection: bind(\.key, ".")) {
                    ForEach(HotkeyKeys.names, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(width: 100)
                Spacer()
            }
            HStack(spacing: 6) {
                Text("To").frame(width: 44, alignment: .leading)
                Picker("", selection: bind(\.action, "right")) {
                    Text("Right-click").tag("right")
                    Text("Left-click").tag("left")
                    Text("Double-click").tag("double")
                    Text("Middle-click").tag("middle")
                }
                .labelsHidden().frame(width: 150)
                Spacer()
            }
        }
        .padding(.vertical, 4)
    }
}
