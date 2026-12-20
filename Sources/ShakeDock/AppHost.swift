import Foundation

/// Lets actions that run outside the ring (gestures) reach app-level features.
final class AppHost {
    static let shared = AppHost()
    var host = RadialHost(close: {}, openTray: {}, openSettings: {})
    var openRing: () -> Void = {}
    /// The text selected in the app you were in when the ring opened .
    var selection: String?

    /// Runs a ring entry without opening a ring. Dynamic rings and groups are ignored.
    func run(_ entry: MenuEntry) {
        guard let item = RadialModel.buildItem(entry, host: host),
              item.submenu == nil, item.loader == nil else { return }
        item.action?()
    }
}
