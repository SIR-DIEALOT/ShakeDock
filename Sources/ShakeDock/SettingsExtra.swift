import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Pickers

func pickAppPaths() -> [String] {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = true
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.prompt = "Choose"
    NSApp.activate(ignoringOtherApps: true)
    return panel.runModal() == .OK ? panel.urls.map { $0.path } : []
}

func pickFilePaths() -> [String] {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.prompt = "Choose"
    NSApp.activate(ignoringOtherApps: true)
    return panel.runModal() == .OK ? panel.urls.map { $0.path } : []
}

/// A button that lets you pick any action (built-in, app, file, website, keystroke).
struct ActionMenu: View {
    let label: String
    let onPick: (MenuEntry) -> Void
    @State private var customKind: CustomKind?

    var body: some View {
        Menu(label) {
            ForEach(Catalog.categories, id: \.self) { cat in
                let defs = Catalog.all.filter { $0.category == cat && $0.loader == nil }
                if !defs.isEmpty {
                    Menu(cat) {
                        ForEach(defs) { def in
                            Button { onPick(MenuEntry(kind: .builtin, value: def.id)) } label: {
                                Label(def.title, systemImage: def.symbol)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("App…") { for p in pickAppPaths().prefix(1) { onPick(MenuEntry(kind: .app, value: p)) } }
            Button("Folder or File…") { for p in pickFilePaths().prefix(1) { onPick(MenuEntry(kind: .path, value: p)) } }
            Button("Keystroke…") { customKind = .keys }
        }
        .fixedSize()
        .sheet(item: $customKind) { kind in CustomItemSheet(kind: kind) { onPick($0) } }
    }
}
