import SwiftUI
import AppKit

/// A live picture of the ring being edited. Drag items to rearrange; drag one outside the ring to remove it.
struct RingPreviewEditor: View {
    @ObservedObject var store = ConfigStore.shared
    @ObservedObject var state = AppState.shared
    let ring: String
    @Binding var selectedID: UUID?
    @Binding var undo: [MenuEntry]?

    @State private var dragID: UUID?
    @State private var dragPoint: CGPoint = .zero

    private let side: CGFloat = 380
    private let R: CGFloat = 122
    private let bubble: CGFloat = 52
    private var center: CGPoint { CGPoint(x: side / 2, y: side / 2) }

    private var entries: [MenuEntry] { store.entries(for: ring) }

    private var ringTitle: String {
        if ring == "main" { return "Main ring" }
        if let r = store.rings.first(where: { $0.id == ring }) { return r.name }
        return store.groups.first { $0.id == ring }?.name ?? "Ring"
    }

    private func slot(_ i: Int, of n: Int) -> CGPoint {
        let a = Double(i) * 2 * Double.pi / Double(max(n, 1))
        return CGPoint(x: center.x + R * CGFloat(sin(a)), y: center.y - R * CGFloat(cos(a)))
    }

    private func targetIndex(for p: CGPoint, count n: Int) -> Int {
        guard n > 0 else { return 0 }
        let dx = Double(p.x - center.x)
        let dy = Double(p.y - center.y)
        var a = atan2(dx, -dy)
        if a < 0 { a += 2 * Double.pi }
        return Int((a / (2 * Double.pi) * Double(n)).rounded()) % n
    }

    private var removing: Bool {
        dragID != nil && hypot(dragPoint.x - center.x, dragPoint.y - center.y) > R + 52
    }

    /// The order the items would have if you let go right now.
    private var liveOrder: [MenuEntry] {
        let list = entries
        guard let id = dragID, let from = list.firstIndex(where: { $0.id == id }) else { return list }
        var out = list
        let item = out.remove(at: from)
        if removing { return out }
        out.insert(item, at: min(targetIndex(for: dragPoint, count: list.count), out.count))
        return out
    }

    private func commit() {
        let before = entries
        let after = liveOrder
        if after.map({ $0.id }) != before.map({ $0.id }) {
            undo = before
            store.setEntries(after, for: ring)
        }
        if removing { selectedID = nil }
    }

    var body: some View {
        let order = liveOrder
        let n = order.count
        ZStack {
            Circle()
                .fill(Color.primary.opacity(0.05))
                .frame(width: 2 * R + 74, height: 2 * R + 74)
                .position(center)
            Circle()
                .strokeBorder(removing ? Color.red.opacity(0.7) : Color.primary.opacity(0.10),
                              style: StrokeStyle(lineWidth: removing ? 2 : 1, dash: removing ? [6, 5] : []))
                .frame(width: 2 * R + 74, height: 2 * R + 74)
                .position(center)

            if n > 0 {
                ForEach(0..<n, id: \.self) { i in
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: bubble + 8, height: bubble + 8)
                        .position(slot(i, of: n))
                }
            }

            ForEach(entries) { e in
                bubbleView(e)
                    .contentShape(Circle())
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named("ringPreview"))
                            .onChanged { v in
                                if dragID == nil { dragID = e.id; selectedID = e.id }
                                dragPoint = v.location
                            }
                            .onEnded { v in
                                dragPoint = v.location
                                commit()
                                dragID = nil
                            }
                    )
                    .onTapGesture { selectedID = e.id }
                    .position(position(for: e, in: order))
                    .transaction { t in if dragID == e.id { t.animation = nil } }
                    .zIndex(dragID == e.id ? 10 : 0)
            }

            centerLabel.position(center)
        }
        .frame(width: side, height: side)
        .coordinateSpace(name: "ringPreview")
        .animation(Motion.spring(0.32), value: order.map { $0.id })
    }

    private func position(for e: MenuEntry, in order: [MenuEntry]) -> CGPoint {
        if dragID == e.id { return dragPoint }
        let idx = order.firstIndex(where: { $0.id == e.id }) ?? 0
        return slot(idx, of: order.count)
    }

    private func bubbleView(_ e: MenuEntry) -> some View {
        let d = store.describe(e)
        let isSelected = selectedID == e.id
        let isDragged = dragID == e.id
        let hasArrow = e.kind == .group || Catalog.byID[e.value]?.loader != nil
        return ZStack {
            Circle().fill(isDragged ? (removing ? Color.red.opacity(0.85) : state.accentColor)
                                    : Color.primary.opacity(0.14))
            if isSelected && !isDragged {
                Circle().strokeBorder(state.accentColor, lineWidth: 3)
            }
            if let path = d.iconPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 34, height: 34)
            } else {
                Image(systemName: d.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isDragged ? Color.white : Color.primary)
            }
            if hasArrow {
                Image(systemName: "chevron.right.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white, state.accentColor)
                    .offset(x: 19, y: 19)
            }
        }
        .frame(width: bubble, height: bubble)
        .scaleEffect(isDragged ? 1.15 : 1)
        .shadow(color: Color.black.opacity(isDragged ? 0.25 : 0), radius: 8, y: 3)
        .help(d.title)
    }

    private var centerLabel: some View {
        VStack(spacing: 3) {
            if let id = dragID, let e = entries.first(where: { $0.id == id }) {
                Text(removing ? "Release to remove" : store.describe(e).title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(removing ? Color.red : Color.primary)
                    .multilineTextAlignment(.center)
            } else if let id = selectedID, let e = entries.first(where: { $0.id == id }) {
                Text(store.describe(e).title)
                    .font(.system(size: 13, weight: .semibold))
                    .multilineTextAlignment(.center)
                Text("drag to move").font(.system(size: 10)).foregroundStyle(.secondary)
            } else {
                Text(ringTitle).font(.system(size: 14, weight: .semibold))
                Text(entries.isEmpty ? "Add items below" : "\(entries.count) of \(ConfigStore.maxPerRing)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 118)
    }
}
