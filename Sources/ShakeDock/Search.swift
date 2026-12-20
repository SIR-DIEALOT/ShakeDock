import AppKit

struct SearchHit {
    let item: RadialItem
    let score: Int
    let rank: Int          // 0 = action, 1 = app, 2 = file
}

/// Powers type-to-search: actions from the catalog and your rings, installed apps, and files (Spotlight).
enum SearchIndex {
    private static var apps: [(name: String, path: String)] = []
    private static var lastScan = Date.distantPast
    private static var scanning = false

    static func warm() { rescan() }

    /// Looks for apps again when the list is more than a minute old, so a freshly installed app shows up
    /// without restarting ShakeDock.
    static func refreshIfStale() {
        if Date().timeIntervalSince(lastScan) > 60 { rescan() }
    }

    private static func rescan() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .utility).async {
            let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        "/System/Library/CoreServices/Applications", NSHomeDirectory() + "/Applications"]
            var found: [(name: String, path: String)] = [("Finder", "/System/Library/CoreServices/Finder.app")]
            var seenPaths = Set<String>()

            // apps in the folder itself, and one level of sub-folders (Utilities, "Adobe Photoshop 2025", Setapp…)
            func scan(_ dir: String, depth: Int) {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
                for n in names where !n.hasPrefix(".") {
                    let path = dir + "/" + n
                    if n.hasSuffix(".app") {
                        if seenPaths.insert(path).inserted { found.append((name: String(n.dropLast(4)), path: path)) }
                    } else if depth > 0 {
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                            scan(path, depth: depth - 1)
                        }
                    }
                }
            }
            for dir in dirs { scan(dir, depth: 1) }
            DispatchQueue.main.async {
                apps = found
                lastScan = Date()
                scanning = false
            }
        }
    }

    static func score(_ title: String, _ q: String) -> Int {
        let t = title.lowercased()
        if t == q { return 100 }
        if t.hasPrefix(q) { return 80 }
        let words = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.contains(where: { $0.hasPrefix(q) }) { return 60 }
        if t.contains(q) { return 40 }
        // loose "letters in order" match, e.g. "scr" -> "Screenshot"
        guard q.count >= 3 else { return 0 }          // too short to match loosely without noise
        var idx = t.startIndex
        for ch in q {
            guard let r = t[idx...].firstIndex(of: ch) else { return 0 }
            idx = t.index(after: r)
        }
        return 10
    }

    /// Fast, in-memory part of the search: actions and apps.
    static func quick(query: String, host: RadialHost) -> [SearchHit] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        refreshIfStale()
        var hits: [SearchHit] = []
        var seen = Set<String>()

        func consider(_ item: RadialItem?, rank: Int) {
            guard let item = item else { return }
            let key = item.title.lowercased()
            guard !seen.contains(key) else { return }
            let s = score(item.title, q)
            guard s > 0 else { return }
            seen.insert(key)
            hits.append(SearchHit(item: item, score: s, rank: rank))
        }

        // Time zones
        if let tz = TimeZoneTool.answer(q) {
            hits.append(SearchHit(item: RadialItem(title: "= \(tz.text)", symbol: "clock.fill", badge: tz.badge,
                                                   action: { Calculator.copy(tz.text) }),
                                  score: 999, rank: -1))
        }

        // Maths answers come first
        if let r = Calculator.searchResult(q) {
            hits.append(SearchHit(item: RadialItem(title: "= \(r)", symbol: "equal.circle.fill",
                                                   badge: r.count <= 9 ? r : String(r.prefix(8)) + "…",
                                                   action: { Calculator.copy(r) }),
                                  score: ambiguousMath(q) ? 50 : 1000, rank: -1))
        }

        let store = ConfigStore.shared
        for def in Catalog.all {
            consider(RadialModel.buildItem(MenuEntry(kind: .builtin, value: def.id), host: host), rank: 0)
        }
        let entries = store.main + store.rings.flatMap { $0.entries } + store.groups.flatMap { $0.entries }
        for e in entries where e.kind != .group { consider(RadialModel.buildItem(e, host: host), rank: 0) }

        for app in apps {
            let path = app.path
            consider(RadialItem(title: app.name, appPath: path, action: { AppState.shared.launch(path) }), rank: 1)
        }
        return hits
    }

    /// "12-31" could be a date, a part number or a sum: don't let it jump to the top.
    private static func ambiguousMath(_ q: String) -> Bool {
        q.range(of: #"^\d+-\d+$"#, options: .regularExpression) != nil
    }

    /// Slower part: files by name through Spotlight.
    static func files(query: String, completion: @escaping ([SearchHit]) -> Void) {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { completion([]); return }
        DispatchQueue.global(qos: .userInitiated).async {
            // Spotlight can occasionally stall, so give it a few seconds at most
            // A metadata query, not "-name <text>": typed text beginning with "-" must never be read as an option.
            let safe = q.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let out = SystemControls.runLimited("/usr/bin/mdfind",
                                                ["-onlyin", NSHomeDirectory(), "kMDItemDisplayName == \"*\(safe)*\"cd"],
                                                timeout: 3, mergeStderr: false).output
            let paths = out.split(separator: "\n").map { String($0) }
                .filter { !$0.contains("/Library/") && !$0.contains("/.") && !$0.hasSuffix(".app") }
            let hits = paths.prefix(60).compactMap { p -> SearchHit? in
                let name = (p as NSString).lastPathComponent
                let s = score(name, q)
                guard s > 0 else { return nil }
                return SearchHit(item: RadialItem(title: name, appPath: p,
                                                  action: { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }),
                                 score: s, rank: 2)
            }
            completion(Array(hits.sorted { $0.score > $1.score }.prefix(6)))
        }
    }
}
