import SwiftUI
import AppKit

/// Scrolling page that holds a stack of cards.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content() }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

struct CardStyle {
    let icon: String
    let color: Color

    // The first keyword found in a card's title decides its icon and colour.
    private static let table: [(String, String, Color)] = [
        ("auto clicker", "hand.tap.fill", .purple),
        ("what to click", "hand.point.up.left.fill", .blue),
        ("how often", "timer", .teal),
        ("when to stop", "stop.circle.fill", .red),
        ("shortcut", "command", .indigo),
        ("choose a ring", "circle.grid.cross", .blue),
        ("ring preview", "circle.dashed", .blue),
        ("progress", "circle.dotted", .purple),
        ("feedback", "speaker.wave.2.fill", .pink),
        ("ring", "circle.grid.cross", .blue),
        ("shake", "hand.wave.fill", .orange),
        ("don't open", "nosign", .red),
        ("search engine", "magnifyingglass", .teal),
        ("shortcuts", "bolt.fill", .yellow),
        ("search", "magnifyingglass", .teal),
        ("tray", "tray.fill", .indigo),
        ("clipboard", "doc.on.clipboard.fill", .green),
        ("calculator", "plusminus.circle.fill", .orange),
        ("colour", "eyedropper", .pink),
        ("general", "gearshape.fill", .gray),
        ("where it appears", "rectangle.inset.topright.filled", .purple),
        ("how the page fits", "arrow.up.left.and.arrow.down.right", .purple),
        ("behavior", "slider.horizontal.3", .gray),
        ("try it", "play.fill", .green),
        ("timer", "timer", .red),
        ("right now", "clock.fill", .red),
        ("timetable", "calendar", .blue),
        ("to-do", "checklist", .green),
        ("calendar", "calendar.badge.clock", .orange),
        ("draw to trigger", "scribble.variable", .pink),
        ("what each shape", "square.grid.2x2.fill", .purple),
        ("test a shape", "testtube.2", .teal),
        ("create a new shape", "plus.circle.fill", .green),
        ("keyboard as mouse", "keyboard.fill", .orange),
        ("rules", "list.bullet", .blue),
        ("apps", "app.fill", .blue)
    ]

    static func `for`(_ title: String) -> CardStyle {
        let t = title.lowercased()
        for (key, icon, color) in table where t.contains(key) { return CardStyle(icon: icon, color: color) }
        return CardStyle(icon: "sparkles", color: .accentColor)
    }
}

/// A rounded card with a coloured icon and a title.
struct Card<Content: View>: View {
    let title: String
    let icon: String?
    let content: () -> Content

    init(_ title: String, icon: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content
    }

    var body: some View {
        let style = CardStyle.for(title)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon ?? style.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(style.color.gradient))
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            VStack(alignment: .leading, spacing: 10) { content() }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        .shadow(color: Color.black.opacity(0.05), radius: 6, y: 2)
    }
}
