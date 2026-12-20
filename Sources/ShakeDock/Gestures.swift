import SwiftUI
import AppKit

// MARK: - Shapes and recognition ($1 unistroke recogniser, y-down points)

struct ShapeTemplate: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var xs: [Double]
    var ys: [Double]
    var rotationInvariant: Bool
    var builtin = false

    var points: [CGPoint] { zip(xs, ys).map { CGPoint(x: $0, y: $1) } }
}

struct ShapeBinding: Codable, Identifiable, Hashable {
    var id = UUID()
    var shape: String
    var bundleID: String = "*"
    var appName: String = "Any app"
    var entry: MenuEntry
}

enum ShapeRecognizer {
    static let n = 64
    static let size: CGFloat = 250

    static func pathLength(_ p: [CGPoint]) -> CGFloat {
        guard p.count > 1 else { return 0 }
        var d: CGFloat = 0
        for i in 1..<p.count { d += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y) }
        return d
    }

    static func resample(_ points: [CGPoint], _ count: Int) -> [CGPoint] {
        guard points.count > 1 else { return points }
        var pts = points
        let interval = pathLength(pts) / CGFloat(count - 1)
        guard interval > 0 else { return points }
        var acc: CGFloat = 0
        var out: [CGPoint] = [pts[0]]
        var i = 1
        while i < pts.count {
            let d = hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
            if d > 0, acc + d >= interval {
                let t = (interval - acc) / d
                let q = CGPoint(x: pts[i - 1].x + t * (pts[i].x - pts[i - 1].x),
                                y: pts[i - 1].y + t * (pts[i].y - pts[i - 1].y))
                out.append(q)
                pts.insert(q, at: i)
                acc = 0
            } else {
                acc += d
            }
            i += 1
        }
        while out.count < count { out.append(pts[pts.count - 1]) }
        return Array(out.prefix(count))
    }

    static func centroid(_ p: [CGPoint]) -> CGPoint {
        let c = CGFloat(max(p.count, 1))
        return CGPoint(x: p.reduce(0) { $0 + $1.x } / c, y: p.reduce(0) { $0 + $1.y } / c)
    }

    static func normalize(_ raw: [CGPoint], rotate: Bool) -> [CGPoint] {
        var pts = resample(raw, n)
        guard pts.count == n else { return pts }
        if rotate {
            let c = centroid(pts)
            let angle = atan2(c.y - pts[0].y, c.x - pts[0].x)
            let cosA: CGFloat = cos(-angle)
            let sinA: CGFloat = sin(-angle)
            pts = pts.map { p in
                let dx: CGFloat = p.x - c.x
                let dy: CGFloat = p.y - c.y
                let rx: CGFloat = dx * cosA - dy * sinA + c.x
                let ry: CGFloat = dx * sinA + dy * cosA + c.y
                return CGPoint(x: rx, y: ry)
            }
        }
        let minX = pts.map { $0.x }.min() ?? 0, maxX = pts.map { $0.x }.max() ?? 1
        let minY = pts.map { $0.y }.min() ?? 0, maxY = pts.map { $0.y }.max() ?? 1
        let w = max(maxX - minX, 1), h = max(maxY - minY, 1)
        pts = pts.map { p in
            let nx: CGFloat = (p.x - minX) * size / w
            let ny: CGFloat = (p.y - minY) * size / h
            return CGPoint(x: nx, y: ny)
        }
        let c = centroid(pts)
        return pts.map { CGPoint(x: $0.x - c.x, y: $0.y - c.y) }
    }

    static func distance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        guard a.count == b.count, !a.isEmpty else { return .greatestFiniteMagnitude }
        var d: CGFloat = 0
        for i in 0..<a.count { d += hypot(a[i].x - b[i].x, a[i].y - b[i].y) }
        return d / CGFloat(a.count)
    }

    /// Returns the best matching shape name and a 0...1 score.
    static func recognize(_ raw: [CGPoint], templates: [ShapeTemplate]) -> (name: String, score: Double)? {
        guard raw.count > 5 else { return nil }
        let rotated = normalize(raw, rotate: true)
        let upright = normalize(raw, rotate: false)
        let half = 0.5 * sqrt(2 * size * size)
        var best: (name: String, score: Double)?
        for t in templates {
            let tp = normalize(t.points, rotate: t.rotationInvariant)
            let d = distance(t.rotationInvariant ? rotated : upright, tp)
            let score = Double(1 - d / half)
            if best == nil || score > best!.score { best = (t.name, score) }
        }
        return best
    }
}

enum ShapeLibrary {
    private static func poly(_ name: String, _ pts: [(Double, Double)], invariant: Bool = false) -> ShapeTemplate {
        ShapeTemplate(name: name, xs: pts.map { $0.0 }, ys: pts.map { $0.1 }, rotationInvariant: invariant, builtin: true)
    }

    private static func circle(clockwise: Bool) -> ShapeTemplate {
        var pts: [(Double, Double)] = []
        for i in 0...48 {
            let a = Double(i) / 48 * 2 * Double.pi * (clockwise ? 1 : -1)
            pts.append((sin(a), -cos(a)))                        // starts at the top
        }
        return poly("Circle", pts, invariant: true)
    }

    static let builtins: [ShapeTemplate] = [
        circle(clockwise: true),
        circle(clockwise: false),
        poly("Check", [(0, 0.55), (0.3, 0.9), (1, 0)]),
        poly("V", [(0, 0), (0.5, 1), (1, 0)]),
        poly("L", [(0, 0), (0, 1), (0.7, 1)]),
        poly("Z", [(0, 0), (1, 0), (0, 1), (1, 1)]),
        poly("Triangle", [(0.5, 0), (1, 1), (0, 1), (0.5, 0)], invariant: true)
    ]
    static let builtinNames = ["Circle", "Check", "Triangle", "Z", "L", "V"]
}

// MARK: - Store

final class GestureStore: ObservableObject {
    static let shared = GestureStore()
    private let d = UserDefaults.standard

    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "shapesEnabled") } }
    @Published var ctrl: Bool { didSet { d.set(ctrl, forKey: "shapeCtrl") } }
    @Published var opt: Bool { didSet { d.set(opt, forKey: "shapeOpt") } }
    @Published var shift: Bool { didSet { d.set(shift, forKey: "shapeShift") } }
    @Published var cmd: Bool { didSet { d.set(cmd, forKey: "shapeCmd") } }
    @Published var strictness: Double { didSet { d.set(strictness, forKey: "shapeStrict") } }
    @Published var showTrail: Bool { didSet { d.set(showTrail, forKey: "shapeTrail") } }
    @Published var userShapes: [ShapeTemplate] {
        didSet { d.set(try? JSONEncoder().encode(userShapes), forKey: "shapeUser") }
    }
    @Published var bindings: [ShapeBinding] {
        didSet { d.set(try? JSONEncoder().encode(bindings), forKey: "shapeBindings") }
    }

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "shapesEnabled") as? Bool ?? true
        ctrl = d.object(forKey: "shapeCtrl") as? Bool ?? true
        opt = d.object(forKey: "shapeOpt") as? Bool ?? true
        shift = d.object(forKey: "shapeShift") as? Bool ?? false
        cmd = d.object(forKey: "shapeCmd") as? Bool ?? false
        strictness = d.object(forKey: "shapeStrict") as? Double ?? 0.75
        showTrail = d.object(forKey: "shapeTrail") as? Bool ?? true
        if let data = d.data(forKey: "shapeUser"),
           let list = try? JSONDecoder().decode([ShapeTemplate].self, from: data) { userShapes = list } else { userShapes = [] }
        if let data = d.data(forKey: "shapeBindings"),
           let list = try? JSONDecoder().decode([ShapeBinding].self, from: data) {
            // actions removed in an update are swapped for a replacement (or dropped)
            let swap = ["sys.lock": "util.calculator", "sys.showDesktop": "sys.screenshot", "sched.done": "music.next"]
            bindings = list.compactMap { item -> ShapeBinding? in
                var b = item
                if b.entry.kind == .url || b.entry.kind == .shortcut { return nil }
                if b.entry.kind == .builtin && Catalog.byID[b.entry.value] == nil {
                    guard let to = swap[b.entry.value] else { return nil }
                    b.entry = MenuEntry(kind: .builtin, value: to)
                }
                return b
            }
        } else {
            func b(_ shape: String, _ id: String) -> ShapeBinding {
                ShapeBinding(shape: shape, entry: MenuEntry(kind: .builtin, value: id))
            }
            bindings = [b("Circle", "app.openRing"), b("Check", "music.next"), b("Triangle", "pomo.toggle"),
                        b("Z", "music.playpause"), b("L", "util.calculator"), b("V", "sys.screenshot")]
        }
    }

    var drawFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if ctrl { f.insert(.control) }
        if opt { f.insert(.option) }
        if shift { f.insert(.shift) }
        if cmd { f.insert(.command) }
        return f
    }

    var allTemplates: [ShapeTemplate] { ShapeLibrary.builtins + userShapes }

    var shapeNames: [String] {
        var names = ShapeLibrary.builtinNames
        for s in userShapes where !names.contains(s.name) { names.append(s.name) }
        return names
    }

    func recognize(_ points: [CGPoint]) -> (name: String, score: Double)? {
        ShapeRecognizer.recognize(points, templates: allTemplates)
    }

    func binding(for shape: String, front: String?) -> ShapeBinding? {
        if let f = front, let b = bindings.first(where: { $0.shape == shape && $0.bundleID == f }) { return b }
        return bindings.first { $0.shape == shape && $0.bundleID == "*" }
    }

    func addUserShape(name: String, strokes: [[CGPoint]], rotationInvariant: Bool) {
        for s in strokes {
            let pts = ShapeRecognizer.resample(s, ShapeRecognizer.n)
            userShapes.append(ShapeTemplate(name: name, xs: pts.map { Double($0.x) }, ys: pts.map { Double($0.y) },
                                            rotationInvariant: rotationInvariant))
        }
    }

    func deleteUserShape(named name: String) {
        userShapes.removeAll { $0.name == name }
        // a built-in shape with the same name still exists, so keep what it is bound to
        if !ShapeLibrary.builtinNames.contains(name) { bindings.removeAll { $0.shape == name } }
    }
}

// MARK: - Drawing on screen

final class TrailView: NSView {
    var points: [CGPoint] = []

    override func draw(_ dirtyRect: NSRect) {
        guard points.count > 1, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let color = NSColor(AppState.shared.accentColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for (width, alpha) in [(CGFloat(16), CGFloat(0.22)), (CGFloat(5), CGFloat(1))] {
            ctx.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
            ctx.setLineWidth(width)
            ctx.beginPath()
            ctx.move(to: points[0])
            for p in points.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        }
    }
}

final class TrailWindow {
    private let window: NSWindow
    private let view: TrailView

    init() {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let v = TrailView(frame: NSRect(origin: .zero, size: screen.frame.size))
        w.contentView = v
        window = w
        view = v
    }

    /// Covers the screen the pointer is on and shows the trail. The same window is reused every time.
    func show(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        view.points = []
        window.setFrame(screen.frame, display: false)
        view.frame = NSRect(origin: .zero, size: screen.frame.size)
        view.needsDisplay = true
        window.orderFrontRegardless()
    }

    func update(_ pts: [CGPoint]) {
        let o = window.frame.origin
        view.points = pts.map { CGPoint(x: $0.x - o.x, y: $0.y - o.y) }
        view.needsDisplay = true
    }

    func hide() { window.orderOut(nil) }
}

final class ShapeDrawer {
    static let shared = ShapeDrawer()
    private var points: [CGPoint] = []
    private var drawing = false
    private var trail: TrailWindow?

    /// Called from the cursor polling loop. Returns true while a shape is being drawn.
    func tick(loc: NSPoint, held: NSEvent.ModifierFlags, pressed: Bool) -> Bool {
        let g = GestureStore.shared
        let want = g.drawFlags
        guard g.enabled, !want.isEmpty else {
            if drawing { cancel() }
            return false
        }

        if held == want && !pressed {
            if !drawing {
                drawing = true
                points = []
                if g.showTrail {
                    let t = trail ?? TrailWindow()
                    trail = t
                    t.show(near: loc)
                }
            }
            if let last = points.last {
                // a held key that's forgotten can't grow the trail forever
                if points.count < 1500, hypot(loc.x - last.x, loc.y - last.y) >= 2.5 {
                    points.append(loc)
                    trail?.update(points)
                }
                return true
            } else {
                points.append(loc)
            }
            trail?.update(points)
            return true
        }
        if drawing { finish() }
        return false
    }

    private func cancel() {
        trail?.hide()
        drawing = false
        points = []
    }

    private func finish() {
        trail?.hide()
        drawing = false
        let raw = points
        points = []

        guard raw.count >= 8, ShapeRecognizer.pathLength(raw) >= 120 else { return }
        let flipped = raw.map { CGPoint(x: $0.x, y: -$0.y) }          // screen y is up, shapes are y-down
        let g = GestureStore.shared

        guard let best = g.recognize(flipped), best.score >= g.strictness else {
            ToastCenter.shared.show(title: "Shape not recognised", subtitle: "Try again, a little slower",
                                    symbol: "scribble.variable", duration: 1.8)
            return
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let b = g.binding(for: best.name, front: front) else {
            ToastCenter.shared.show(title: best.name, subtitle: "No action set for this shape yet",
                                    symbol: "scribble.variable", duration: 2)
            return
        }
        let title = ConfigStore.shared.describe(b.entry).title
        ToastCenter.shared.show(title: best.name, subtitle: "→ \(title)", symbol: "scribble.variable", duration: 1.8)
        AppHost.shared.run(b.entry)
    }
}

// MARK: - Settings

struct ShapeThumb: View {
    let points: [CGPoint]

    var body: some View {
        GeometryReader { geo in
            Path { p in
                let xs: [CGFloat] = points.map { $0.x }
                let ys: [CGFloat] = points.map { $0.y }
                let minX: CGFloat = xs.min() ?? 0
                let maxX: CGFloat = xs.max() ?? 1
                let minY: CGFloat = ys.min() ?? 0
                let maxY: CGFloat = ys.max() ?? 1
                let w: CGFloat = max(maxX - minX, 0.0001)
                let h: CGFloat = max(maxY - minY, 0.0001)
                let longest: CGFloat = max(w, h)
                let box: CGFloat = min(geo.size.width, geo.size.height) * 0.8
                let scale: CGFloat = box / longest
                let offX: CGFloat = (geo.size.width - w * scale) / 2
                let offY: CGFloat = (geo.size.height - h * scale) / 2
                for (i, pt) in points.enumerated() {
                    let qx: CGFloat = (pt.x - minX) * scale + offX
                    let qy: CGFloat = (pt.y - minY) * scale + offY
                    let q = CGPoint(x: qx, y: qy)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
            .stroke(AppState.shared.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 34, height: 34)
    }
}

// A native drawing area: reliable mouse tracking inside a settings form.
final class PadView: NSView {
    var onStroke: (([CGPoint]) -> Void)?
    private var pts: [CGPoint] = []

    override var isFlipped: Bool { true }                       // y grows downward, like the shapes
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 220, height: 220) }

    override func mouseDown(with event: NSEvent) {
        pts = [convert(event.locationInWindow, from: nil)]
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        pts.append(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if pts.count > 5 { onStroke?(pts) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        box.fill()
        NSColor.labelColor.withAlphaComponent(0.2).setStroke()
        box.lineWidth = 1
        box.stroke()

        if pts.isEmpty {
            let hint = "Draw here"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            let size = hint.size(withAttributes: attrs)
            hint.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                      withAttributes: attrs)
            return
        }
        let path = NSBezierPath()
        path.lineWidth = 4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: pts[0])
        for p in pts.dropFirst() { path.line(to: p) }
        NSColor(AppState.shared.accentColor).setStroke()
        path.stroke()
    }
}

struct ShapePad: NSViewRepresentable {
    var onStroke: ([CGPoint]) -> Void

    func makeNSView(context: Context) -> PadView {
        let v = PadView()
        v.onStroke = onStroke
        return v
    }

    func updateNSView(_ v: PadView, context: Context) { v.onStroke = onStroke }
}

struct ShapesTab: View {
    @ObservedObject var g = GestureStore.shared
    @State private var newName = ""
    @State private var strokes: [[CGPoint]] = []
    @State private var rotationMatters = true
    @State private var testResult = "Draw a shape in the box to test it"
    @State private var saveMessage = ""

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespaces) }

    private func update(_ id: UUID, _ change: (inout ShapeBinding) -> Void) {
        if let i = g.bindings.firstIndex(where: { $0.id == id }) { change(&g.bindings[i]) }
    }

    private func scopeMenu(_ b: ShapeBinding) -> some View {
        Menu(b.appName) {
            Button("Any app") { update(b.id) { $0.bundleID = "*"; $0.appName = "Any app" } }
            Divider()
            ForEach(runningAppChoices(), id: \.id) { app in
                Button(app.name) { update(b.id) { $0.bundleID = app.id; $0.appName = app.name } }
            }
            Divider()
            Button("Choose App…") {
                if let app = chooseAppBundle() { update(b.id) { $0.bundleID = app.id; $0.appName = app.name } }
            }
        }
        .fixedSize()
    }

    private func saveShape() {
        guard strokes.count >= 3, !trimmedName.isEmpty else { return }
        let name = trimmedName
        if ShapeLibrary.builtinNames.contains(name) || g.userShapes.contains(where: { $0.name == name }) {
            saveMessage = "There is already a shape called “\(name)”. Pick another name."
            return
        }
        g.addUserShape(name: name, strokes: strokes, rotationInvariant: !rotationMatters)
        // give it an action right away so it's ready to use; change it in the list above
        if !g.bindings.contains(where: { $0.shape == name }) {
            g.bindings.append(ShapeBinding(shape: name, entry: MenuEntry(kind: .builtin, value: "music.playpause")))
        }
        saveMessage = "Saved “\(name)”. It's in the list above. Pick what it should do."
        newName = ""
        strokes = []
    }

    var body: some View {
        PageScroll {
            Card("Draw to trigger") {
                Toggle("Turn on shape gestures", isOn: $g.enabled)
                HStack(spacing: 6) {
                    Text("Hold")
                    Toggle("⌃", isOn: $g.ctrl).toggleStyle(.button)
                    Toggle("⌥", isOn: $g.opt).toggleStyle(.button)
                    Toggle("⇧", isOn: $g.shift).toggleStyle(.button)
                    Toggle("⌘", isOn: $g.cmd).toggleStyle(.button)
                    Text("and move the pointer. Let go to finish.").foregroundStyle(.secondary)
                    Spacer()
                }
                HStack {
                    Text("Strictness")
                    Slider(value: $g.strictness, in: 0.6...0.95)
                    Text("\(Int(g.strictness * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Toggle("Show a glowing trail while drawing", isOn: $g.showTrail)
                Text("Lower strictness is more forgiving but can fire by accident. Shaking pauses while you hold these keys, so pick keys different from your ring's shake keys.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("What each shape does") {
                if g.bindings.isEmpty {
                    Text("No shape actions yet. Add one below.").foregroundStyle(.secondary)
                }
                ForEach(g.bindings) { b in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            if let t = g.allTemplates.first(where: { $0.name == b.shape }) { ShapeThumb(points: t.points) }
                            Picker("", selection: Binding(get: { b.shape }, set: { v in update(b.id) { $0.shape = v } })) {
                                ForEach(g.shapeNames, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                            Spacer()
                            Button { g.bindings.removeAll { $0.id == b.id } } label: { Image(systemName: "minus.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.red)
                        }
                        HStack(spacing: 8) {
                            Text("Does").foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                            ActionMenu(label: ConfigStore.shared.describe(b.entry).title) { e in
                                update(b.id) { $0.entry = e }
                            }
                            Spacer()
                        }
                        HStack(spacing: 8) {
                            Text("In").foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                            scopeMenu(b)
                            Spacer()
                        }
                    }
                    .padding(.vertical, 4)
                }
                Button("Add Shape Action") {
                    g.bindings.append(ShapeBinding(shape: g.shapeNames.first ?? "Circle",
                                                   entry: MenuEntry(kind: .builtin, value: "music.playpause")))
                }
                Text("An app-specific action beats an \"Any app\" action for the same shape.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Test a shape") {
                HStack(alignment: .top, spacing: 18) {
                    ShapePad { stroke in
                        if let r = g.recognize(stroke) {
                            let pct = Int(r.score * 100)
                            testResult = r.score >= g.strictness
                                ? "\(r.name)  (\(pct)%)"
                                : "Not recognised. Closest: \(r.name) (\(pct)%)"
                        } else {
                            testResult = "Not recognised"
                        }
                    }
                    .frame(width: 220, height: 220)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(testResult).font(.headline)
                        Text("Starter shapes: Circle, Check, Triangle, Z, L, V. Draw them the way they look on this page.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Card("Create a new shape") {
                Text("1. Type a name.   2. Draw the shape in the box three times.   3. Save it.")
                    .font(.callout)
                HStack(alignment: .top, spacing: 18) {
                    ShapePad { stroke in
                        saveMessage = ""
                        if strokes.count < 3 { strokes.append(stroke) }
                    }
                    .frame(width: 220, height: 220)

                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Shape name", text: $newName)
                            .textFieldStyle(.roundedBorder)

                        HStack(spacing: 8) {
                            ForEach(0..<3, id: \.self) { i in
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.primary.opacity(i < strokes.count ? 0.12 : 0.05))
                                        .frame(width: 44, height: 44)
                                    if i < strokes.count { ShapeThumb(points: strokes[i]) }
                                    else { Text("\(i + 1)").foregroundStyle(.secondary) }
                                }
                            }
                            Text("\(min(strokes.count, 3)) of 3").foregroundStyle(.secondary)
                        }

                        Toggle("Direction and angle matter", isOn: $rotationMatters)

                        HStack {
                            Button("Save shape") { saveShape() }
                                .buttonStyle(.borderedProminent)
                                .disabled(strokes.count < 3 || trimmedName.isEmpty)
                            Button("Start over") { strokes = []; saveMessage = "" }
                                .disabled(strokes.isEmpty)
                        }

                        if strokes.count >= 3 && trimmedName.isEmpty {
                            Text("Give it a name to save it.").font(.caption).foregroundStyle(.orange)
                        } else if !saveMessage.isEmpty {
                            Text(saveMessage).font(.caption).foregroundStyle(.green)
                        }
                    }
                }

                ForEach(Array(Set(g.userShapes.map { $0.name })).sorted(), id: \.self) { name in
                    HStack {
                        if let t = g.userShapes.first(where: { $0.name == name }) { ShapeThumb(points: t.points) }
                        Text(name)
                        Spacer()
                        Button("Delete") { g.deleteUserShape(named: name) }
                    }
                }
            }
        }
    }
}
