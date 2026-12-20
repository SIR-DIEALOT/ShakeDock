import AppKit

struct MusicTrack {
    let name: String
    let artist: String
    let album: String
    let pid: String
}

/// Search your Apple Music library from the ring and play what you find.
enum MusicLibrary {
    private static let queue = DispatchQueue(label: "shakedock.musicsearch", qos: .userInitiated)

    /// What to look for, if this typing should search Apple Music.
    /// "play blinding lights" always does (and opens Music if needed); other typing does when Music is already open.
    /// Only "play " may launch Music: "music production" or "song book" must not start an app you didn't ask for.
    static func musicQuery(from query: String) -> (text: String, explicit: Bool)? {
        guard AppState.shared.musicSearch else { return nil }
        let q = query.trimmingCharacters(in: .whitespaces)
        let lower = q.lowercased()
        if lower.hasPrefix("play ") {
            let rest = String(q.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            return rest.count >= 2 ? (rest, true) : nil
        }
        for prefix in ["music ", "song "] where lower.hasPrefix(prefix) {
            guard MusicApp.isRunning else { return nil }
            let rest = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return rest.count >= 2 ? (rest, false) : nil
        }
        guard q.count >= 3, MusicApp.isRunning else { return nil }
        return (q, false)
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static var generation = 0
    private static let generationLock = NSLock()

    private static func nextGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        generation += 1
        return generation
    }

    private static func isCurrent(_ g: Int) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return g == generation
    }

    /// Searching again (or typing more) replaces an earlier search that hasn't finished.
    static func search(_ text: String, allowLaunch: Bool, completion: @escaping ([MusicTrack]) -> Void) {
        let gen = nextGeneration()
        if MusicApp.isRunning {
            runSearch(text, gen: gen, completion: completion)
            return
        }
        guard allowLaunch else { completion([]); return }
        MusicApp.open()
        waitForMusic(until: Date().addingTimeInterval(6), gen: gen) { running in
            guard running else { completion([]); return }
            // give the library a moment to load, without blocking anything
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard isCurrent(gen) else { return }
                runSearch(text, gen: gen, completion: completion)
            }
        }
    }

    private static func waitForMusic(until deadline: Date, gen: Int, done: @escaping (Bool) -> Void) {
        guard isCurrent(gen) else { return }
        if MusicApp.isRunning { done(true); return }
        if Date() > deadline { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { waitForMusic(until: deadline, gen: gen, done: done) }
    }

    private static func runSearch(_ text: String, gen: Int, completion: @escaping ([MusicTrack]) -> Void) {
        queue.async {
            guard isCurrent(gen) else { return }
            let script = """
            tell application "Music"
                try
                    set found to search (first library playlist) for "\(esc(text))"
                    set out to {}
                    set n to count of found
                    if n > 14 then set n to 14
                    repeat with i from 1 to n
                        set t to item i of found
                        set end of out to (name of t) & "|~|" & (artist of t) & "|~|" & (album of t) & "|~|" & (persistent ID of t)
                    end repeat
                    set AppleScript's text item delimiters to "||~||"
                    return out as text
                on error
                    return ""
                end try
            end tell
            """
            let raw = SystemControls.osa(script)
            guard isCurrent(gen) else { return }
            let tracks = raw.components(separatedBy: "||~||").compactMap { row -> MusicTrack? in
                let f = row.components(separatedBy: "|~|")
                guard f.count == 4, !f[3].isEmpty else { return nil }
                return MusicTrack(name: f[0], artist: f[1], album: f[2], pid: f[3])
            }
            completion(tracks)
        }
    }

    static func play(_ t: MusicTrack) {
        SystemControls.osaAsync("tell application \"Music\" to play (first track of (first library playlist) whose persistent ID is \"\(esc(t.pid))\")")
    }

    /// Plays every song of an album or by an artist, through a temporary playlist ("ShakeDock Queue").
    /// Albums are matched together with their artist, so two different "Greatest Hits" albums don't merge.
    static func playCollection(album: String?, artist: String?) {
        let condition: String
        if let album = album, !album.isEmpty {
            if let artist = artist, !artist.isEmpty {
                condition = "album is \"\(esc(album))\" and (artist is \"\(esc(artist))\" or album artist is \"\(esc(artist))\")"
            } else {
                condition = "album is \"\(esc(album))\""
            }
        } else if let artist = artist, !artist.isEmpty {
            // "contains" so songs credited to "Artist & Someone" or "Artist feat. …" are included
            condition = "artist contains \"\(esc(artist))\" or album artist is \"\(esc(artist))\""
        } else {
            return
        }
        SystemControls.osaAsync("""
        tell application "Music"
            try
                delete (every user playlist whose name is "ShakeDock Queue")
            end try
            set pl to make new user playlist with properties {name:"ShakeDock Queue"}
            set tr to (every track of (first library playlist) whose \(condition))
            set n to count of tr
            if n > 300 then
                set tr to items 1 thru 300 of tr
                set n to 300
            end if
            if n is 0 then return
            try
                duplicate tr to pl
            on error
                repeat with i from 1 to n
                    duplicate (item i of tr) to pl
                end repeat
            end try
            play pl
        end tell
        """)
    }

    static func hits(tracks: [MusicTrack], query: String, explicit: Bool) -> [SearchHit] {
        let q = query.lowercased()
        var out: [SearchHit] = []

        for t in tracks.prefix(8) {
            let s = max(SearchIndex.score(t.name, q), SearchIndex.score(t.artist, q),
                        SearchIndex.score(t.album, q), 35)
            let artistPart = t.artist.isEmpty ? "" : " — " + t.artist
            let item = RadialItem(title: t.name + artistPart, symbol: "music.note", action: { MusicLibrary.play(t) })
            out.append(SearchHit(item: item, score: explicit ? 100 + s / 10 : s, rank: 2))
        }
        if let first = tracks.first {
            if !first.album.isEmpty {
                let album = first.album
                let albumArtist = first.artist
                out.append(SearchHit(item: RadialItem(title: "Play album: \(album)", symbol: "square.stack.fill",
                                                      action: { MusicLibrary.playCollection(album: album, artist: albumArtist) }),
                                     score: explicit ? 96 : 30, rank: 2))
            }
            if !first.artist.isEmpty {
                let artist = first.artist
                out.append(SearchHit(item: RadialItem(title: "Play all by \(artist)", symbol: "music.mic",
                                                      action: { MusicLibrary.playCollection(album: nil, artist: artist) }),
                                     score: explicit ? 95 : 29, rank: 2))
            }
        }
        return out
    }
}
