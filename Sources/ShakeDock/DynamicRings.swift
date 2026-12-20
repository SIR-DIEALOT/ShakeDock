import AppKit

/// Sends a keyboard shortcut to whatever app is in front (used by "Keystroke" ring items).
enum KeyPress {
    static func send(_ hk: Hotkey) {
        guard let code = hk.keyCode else { return }
        var flags: CGEventFlags = []
        if hk.command { flags.insert(.maskCommand) }
        if hk.option { flags.insert(.maskAlternate) }
        if hk.control { flags.insert(.maskControl) }
        if hk.shift { flags.insert(.maskShift) }

        // Wait a beat so the ring is gone and the target app has keyboard focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let src = CGEventSource(stateID: .combinedSessionState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: true)
            let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: false)
            down?.flags = flags
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }

    static func decode(_ value: String) -> Hotkey? {
        guard let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Hotkey.self, from: data)
    }

    static func encode(_ hk: Hotkey) -> String {
        (try? JSONEncoder().encode(hk)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

enum DynamicSources {
    static func recentDownloads(_ done: @escaping ([RadialItem]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let dir = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
            let files = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles])) ?? []
            let partial: Set<String> = ["crdownload", "download", "part", "tmp", "opdownload", "aria2", "unconfirmed"]

            func modified(_ u: URL) -> Date {
                (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            }
            let newest = files.filter { !partial.contains($0.pathExtension.lowercased()) }
                .sorted { modified($0) > modified($1) }
                .prefix(ConfigStore.maxPerRing)

            done(newest.map { url in
                RadialItem(title: url.lastPathComponent, symbol: "doc", appPath: url.path,
                           action: { NSWorkspace.shared.open(url) })
            })
        }
    }


}
