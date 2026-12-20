import SwiftUI
import AppKit

/// One item on the ring. It fades in with the ring; pointing at it fills it with the accent colour.
struct RadialBubble: View {
    let item: RadialItem
    let hovered: Bool
    let position: CGSize
    let index: Int
    let accent: Color
    /// Driven by the ring itself, so a rebuilt item can never be stuck invisible.
    let shown: Bool

    var body: some View {
        ZStack {
            if item.active {
                Circle().strokeBorder(Color.green.opacity(0.9), lineWidth: 2).frame(width: 64, height: 64)
            }
            if let path = item.appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable().frame(width: 38, height: 38)
            } else if let thumb = item.thumb {
                Image(nsImage: thumb).resizable().scaledToFill()
                    .frame(width: 50, height: 50).clipShape(Circle())
            } else if let badge = item.badge {
                Text(badge)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
                    .foregroundStyle(hovered ? Color.white : Color.primary)
                    .frame(width: 48)
            } else {
                Image(systemName: item.symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(hovered ? Color.white : Color.primary)
            }
            if item.submenu != nil || item.loader != nil {
                Image(systemName: "chevron.right.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.white, accent)
                    .offset(x: 23, y: 23)
            }
        }
        .frame(width: 58, height: 58)
        .glass(Circle(), tint: hovered ? accent.opacity(0.85) : nil)
        // pointing at it: a small, quick grow, no bounce
        .scaleEffect(hovered ? Motion.hoverScale : 1)
        .animation(Motion.spring(), value: hovered)
        // appearing: a quick fade with the ring, no travel
        .scaleEffect(shown ? 1 : 0.92)
        .opacity(shown ? 1 : 0)
        .animation(Motion.open, value: shown)
        // sit at this item's place on the ring
        .offset(x: position.width, y: position.height)
        .animation(Motion.spring(), value: position)
    }
}

struct RadialView: View {
    @ObservedObject var model: RadialModel
    @ObservedObject var now = NowPlaying.shared
    @ObservedObject var state = AppState.shared
    @ObservedObject var pomo = Pomodoro.shared
    @Environment(\.colorScheme) private var systemScheme
    let scale: CGFloat
    @State private var ringShown = false

    private let R: CGFloat = 125
    private let side: CGFloat = 520

    private var scheme: ColorScheme {
        switch state.ringStyle {
        case "dark": return .dark
        case "light": return .light
        default: return systemScheme
        }
    }

    var body: some View {
        ZStack {
            progressArcs

            // keyed by position (not by each item's fresh UUID) so refreshing the list never remounts the bubbles
            ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
                RadialBubble(item: item, hovered: model.hover == index, position: position(index),
                             index: index, accent: state.accentColor, shown: ringShown)
            }

            centerDisc
            ZStack { labelPill }.animation(Motion.spring(0.3), value: pillText)
            topSlot.offset(y: -230).animation(Motion.spring(0.35), value: model.isSearching)
            nowPlayingCapsule.offset(y: 230)
        }
        .frame(width: side, height: side)
        .environment(\.colorScheme, scheme)
        .scaleEffect(scale)
        .frame(width: side * scale, height: side * scale)
        .onAppear { ringShown = true }
    }

    private func position(_ i: Int) -> CGSize {
        let n = max(model.items.count, 1)
        let a = Double(i) * 2 * Double.pi / Double(n)
        return CGSize(width: R * CGFloat(sin(a)), height: -R * CGFloat(cos(a)))
    }

    // MARK: Progress arcs around the whole menu

    private var arcsMode: (pomodoro: Bool, song: Bool) {
        let pomoActive = pomo.phase != .idle
        let songActive = now.hasTrack && now.duration > 0
        switch state.progressMode {
        case "off": return (false, false)
        case "pomodoro": return (pomoActive, false)
        case "song": return (false, songActive)
        case "both": return (pomoActive, songActive)
        default: return pomoActive ? (true, false) : (false, songActive)     // auto
        }
    }

    private func arc(progress: Double, diameter: CGFloat, width: CGFloat, color: Color, dim: Bool = false) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: width)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color.opacity(dim ? 0.45 : 1), style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder
    private var progressArcs: some View {
        let mode = arcsMode
        let dSong: CGFloat = 338
        let dPomo: CGFloat = 338 + (mode.song ? 10 : 0)
        ZStack {
            if mode.song {
                TimelineView(.animation(minimumInterval: 0.25)) { ctx in
                    arc(progress: now.progress(at: ctx.date), diameter: dSong, width: 3, color: state.accentColor)
                }
            }
            if mode.pomodoro {
                arc(progress: pomo.progress, diameter: dPomo, width: 3,
                    color: pomo.phase == .work ? Color.orange : Color.green, dim: !pomo.running)
                    .animation(.linear(duration: 1), value: pomo.remaining)
            }
        }
        .scaleEffect(ringShown ? 1 : 0.96)
        .opacity(ringShown ? 1 : 0)
        .animation(Motion.open, value: ringShown)
    }

    private var centerDisc: some View {
        let hovered = model.hover == -1
        return ZStack {
            if model.isSub {
                Circle().fill(Color.primary.opacity(0.12))
                Image(systemName: "chevron.left").font(.system(size: 28, weight: .bold))
            } else {
                if let art = now.art {
                    Image(nsImage: art).resizable().scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "music.note").font(.system(size: 30)).foregroundStyle(.white)
                    }
                }
                if hovered {
                    Color.black.opacity(0.45)
                    Image(systemName: now.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30)).foregroundStyle(.white)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(Circle())
        .padding(5)
        .glass(Circle())
        .scaleEffect(hovered ? 1.03 : 1)
        .animation(Motion.spring(0.3), value: hovered)
        .scaleEffect(ringShown ? 1 : 0.96)
        .opacity(ringShown ? 1 : 0)
        .animation(Motion.open, value: ringShown)
    }

    // MARK: Labels

    private var pillText: String? {
        if let h = model.hover {
            if h == -1 { return model.isSub ? "Back" : (now.isPlaying ? "Pause" : "Play") }
            if h >= 0 && h < model.items.count { return model.items[h].title }
        }
        if let top = model.searchTop { return "↩  " + top }
        return model.isSub ? model.levelTitle : model.ringName
    }

    @ViewBuilder
    private var labelPill: some View {
        if let text = pillText {
            Text(text)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .glass(Capsule())
                .frame(maxWidth: 170)
                .id(text)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .offset(y: 66)
        }
    }

    /// Search box while typing; otherwise the Pomodoro time.
    @ViewBuilder
    private var topSlot: some View {
        VStack(spacing: 5) {
            if model.isSearching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                    Text(model.query).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Rectangle().fill(state.accentColor).frame(width: 1.5, height: 14)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: 260)
                .glass(Capsule())
                .transition(.scale(scale: 0.85).combined(with: .opacity))
                if let hint = model.altHint {
                    Text(hint).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                if pomo.phase != .idle && arcsMode.pomodoro {
                    Text(pomo.statusTitle.trimmingCharacters(in: .whitespaces))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .glass(Capsule())
                }
            }
        }
    }

    @ViewBuilder
    private var nowPlayingCapsule: some View {
        if now.hasTrack { nowPlayingContent }
    }

    private var nowPlayingContent: some View {
        HStack(spacing: 8) {
            Group {
                if let art = now.art {
                    Image(nsImage: art).resizable().scaledToFill()
                } else {
                    Color.primary.opacity(0.15)
                }
            }
            .frame(width: 28, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 0) {
                Text(now.hasTrack ? now.title : "Apple Music")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(now.hasTrack ? now.artist : (MusicApp.isRunning ? "Nothing playing" : "Not running"))
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: 300)
        .glass(Capsule())
        .scaleEffect(ringShown ? 1 : 0.96)
        .opacity(ringShown ? 1 : 0)
        .animation(Motion.open, value: ringShown)
    }
}
