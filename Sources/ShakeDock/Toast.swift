import SwiftUI
import AppKit

final class ToastModel: ObservableObject {
    @Published var title = ""
    @Published var subtitle = ""
    @Published var symbol: String? = nil
    @Published var image: NSImage? = nil
    @Published var swatch: Color? = nil
    @Published var pulse = 0
}

struct ToastView: View {
    @ObservedObject var m: ToastModel
    @State private var shown = true

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let img = m.image {
                    Image(nsImage: img).resizable().scaledToFill()
                } else if let c = m.swatch {
                    ZStack {
                        c
                        if let s = m.symbol {
                            Image(systemName: s).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                } else {
                    ZStack {
                        Color.primary.opacity(0.12)
                        Image(systemName: m.symbol ?? "music.note").font(.system(size: 22))
                    }
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 2) {
                Text(m.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(m.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 320, height: 76, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial))
        .scaleEffect(shown ? 1 : 0.88)
        .animation(Motion.spring(0.4), value: shown)
        .onChange(of: m.pulse) { _ in
            shown = false
            DispatchQueue.main.async { shown = true }
        }
    }
}

/// Small non-interactive banner in the top-right corner (song changes, timer alerts, picked colours...).
final class ToastCenter {
    static let shared = ToastCenter()
    private let model = ToastModel()
    private var panel: FloatingPanel?
    private var hideWork: DispatchWorkItem?
    private var generation = 0          // counts popups, so an old fade-out can never hide a newer popup

    private func screenUnderPointer() -> NSScreen? {
        let m = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main
    }

    func show(title: String, subtitle: String, symbol: String? = nil, image: NSImage? = nil,
              swatch: Color? = nil, duration: TimeInterval = 3.5) {
        DispatchQueue.main.async {
            self.generation += 1
            let gen = self.generation

            self.model.title = title
            self.model.subtitle = subtitle
            self.model.symbol = symbol
            self.model.image = image
            self.model.swatch = swatch
            self.model.pulse += 1

            if self.panel == nil {
                let size = NSSize(width: 320, height: 76)
                let host = NSHostingView(rootView: ToastView(m: self.model))
                host.frame = NSRect(origin: .zero, size: size)
                let p = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
                p.contentView = host
                p.ignoresMouseEvents = true
                p.level = .statusBar
                self.panel = p
            }
            guard let p = self.panel else { return }

            var finalOrigin = p.frame.origin
            if let f = self.screenUnderPointer()?.visibleFrame {
                finalOrigin = NSPoint(x: f.maxX - p.frame.width - 14, y: f.maxY - p.frame.height - 10)
            }
            p.alphaValue = 0
            p.setFrameOrigin(Motion.enabled ? NSPoint(x: finalOrigin.x, y: finalOrigin.y + 22) : finalOrigin)
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.enabled ? 0.45 : 0.15
                // control points above 1 overshoot a little before settling: a bounce
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.45, 0.4, 1)
                p.animator().alphaValue = 1
                p.animator().setFrame(NSRect(origin: finalOrigin, size: p.frame.size), display: true)
            }

            self.hideWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.generation == gen, let p = self.panel else { return }
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                                     completionHandler: {
                    if self.generation == gen { p.orderOut(nil) }
                })
            }
            self.hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    func updateImage(_ image: NSImage?) {
        DispatchQueue.main.async { self.model.image = image }
    }
}
