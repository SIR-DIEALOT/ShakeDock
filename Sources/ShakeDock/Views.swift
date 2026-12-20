import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DropZone: View {
    let symbol: String
    let title: String
    let targeted: Bool
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 24))
            Text(title).font(.caption.bold())
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(targeted ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.5)))
        .scaleEffect(targeted ? 1.06 : 1)
        .animation(Motion.spring(0.3), value: targeted)
    }
}

private let trayDropTypes: [UTType] = [.fileURL, .url, .image, .text]

struct TrayRow: View {
    let item: TrayItem
    @ObservedObject var tray = TrayStore.shared

    var body: some View {
        let options = item.kind == .link ? [] : Converter.options(for: item.url)
        HStack(spacing: 8) {
            // drag from here: the file keeps its exact name and format
            HStack(spacing: 8) {
                Image(nsImage: item.icon).resizable().scaledToFit()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .overlay(TrayDragView(item: item))
            .help("Drag it out to use it. The name and format stay exactly as they were.")

            if tray.busy.contains(item.id) {
                ProgressView().controlSize(.small)
            } else if !options.isEmpty {
                Menu {
                    ForEach(options, id: \.title) { opt in
                        Button(opt.title) { tray.convert(item, using: opt) }
                    }
                } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                .menuStyle(.borderlessButton).fixedSize().help("Convert")
            }

            Menu {
                Button("AirDrop") { tray.share(.sendViaAirDrop, tray.shareables([item])) }
                Button("Mail") { tray.share(.composeEmail, tray.shareables([item])) }
                Button("Messages") { tray.share(.composeMessage, tray.shareables([item])) }
            } label: { Image(systemName: "square.and.arrow.up") }
            .menuStyle(.borderlessButton).fixedSize().help("Share")

            Button { tray.remove(item) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove from tray")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.07)))
    }
}

struct TrayView: View {
    @ObservedObject var tray = TrayStore.shared
    let close: () -> Void
    @State private var addTargeted = false
    @State private var airTargeted = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Shake Tray").font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                DropZone(symbol: "tray.and.arrow.down.fill", title: "Add to Tray", targeted: addTargeted)
                    .onDrop(of: trayDropTypes, isTargeted: $addTargeted) { providers in
                        tray.ingest(providers, showInTray: true) { _ in }
                        return true
                    }
                DropZone(symbol: "airplayaudio", title: "AirDrop", targeted: airTargeted)
                    .onDrop(of: trayDropTypes, isTargeted: $airTargeted) { providers in
                        tray.ingest(providers, showInTray: false) { urls in tray.airDrop(urls) }
                        return true
                    }
            }

            if tray.items.isEmpty {
                Text("Drop files, images, links or text here.\nDrag them back out when you need them.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(tray.items.count) item\(tray.items.count == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu("Share all") {
                        Button("AirDrop") { tray.share(.sendViaAirDrop, tray.shareables(tray.items)) }
                        Button("Mail") { tray.share(.composeEmail, tray.shareables(tray.items)) }
                        Button("Messages") { tray.share(.composeMessage, tray.shareables(tray.items)) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    Button("Clear") { tray.clear() }.buttonStyle(.link)
                }
                .font(.caption)

                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(tray.items) { item in
                            TrayRow(item: item)
                                .transition(.scale(scale: 0.88).combined(with: .opacity))
                        }
                    }
                    .animation(Motion.spring(0.4), value: tray.items.map { $0.id })
                }
            }
        }
        .padding(16)
        .frame(width: 380, height: 440)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.regularMaterial))
        // dropping anywhere else on the panel also adds to the tray
        .onDrop(of: trayDropTypes, isTargeted: nil) { providers in
            tray.ingest(providers, showInTray: true) { _ in }
            return true
        }
    }
}
