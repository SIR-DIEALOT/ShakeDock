import AppKit
import Darwin

enum SystemControls {
    @discardableResult
    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    @discardableResult
    static func osa(_ script: String) -> String {
        // Bounded: a stuck permission prompt or an unresponsive app must not block a worker thread forever.
        let r = runLimited("/usr/bin/osascript", ["-e", script], timeout: 20, mergeStderr: false)
        return r.timedOut ? "" : r.output
    }

    /// Runs a program but gives up after `timeout` seconds (and stops it), so a stuck tool can't hang ShakeDock.
    /// Never blocks on the output pipe after the program has finished or been stopped: a background child that
    /// inherited the pipe (`cmd &`, `code .`) used to be able to hang the caller forever.
    static func runLimited(_ path: String, _ args: [String], timeout: TimeInterval, mergeStderr: Bool = true)
        -> (status: Int32, output: String, timedOut: Bool) {
        final class Box { var data = Data() }
        let box = Box()
        let lock = NSLock()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = mergeStderr ? pipe : FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { lock.lock(); box.data.append(d); lock.unlock() }
        }
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        do { try p.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return (-1, "", false)
        }
        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            let pid = p.processIdentifier
            // stop the children first (terminate() only reaches the shell itself), then the shell
            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            kill.arguments = ["-TERM", "-P", String(pid)]
            try? kill.run()
            kill.waitUntilExit()
            p.terminate()
            if finished.wait(timeout: .now() + 1) == .timedOut { Darwin.kill(pid, SIGKILL) }
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        // Drain whatever is already in the pipe without ever waiting for more.
        let fd = pipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var rest = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            rest.append(buf, count: n)
        }
        lock.lock()
        box.data.append(rest)
        let out = String(data: box.data, encoding: .utf8) ?? ""
        lock.unlock()
        return (p.isRunning ? -1 : p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines), timedOut)
    }

    static func osaAsync(_ script: String) {
        DispatchQueue.global(qos: .userInitiated).async { osa(script) }
    }

    /// Like run(), but also returns the exit status.
    static func runStatus(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    // MARK: Power / system

    static func toggleDarkMode() {
        osaAsync("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
    }

    /// Asks before doing something that can't be undone. Always runs on the main thread.
    static func confirm(_ title: String, detail: String, button: String) -> Bool {
        guard Thread.isMainThread else {
            return DispatchQueue.main.sync { confirm(title, detail: detail, button: button) }
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func emptyTrash() {
        guard confirm("Empty the Trash?", detail: "Everything in the Trash will be deleted for good.",
                      button: "Empty Trash") else { return }
        osaAsync("tell application \"Finder\" to empty trash")
    }

    static func screenshotToClipboard() {
        DispatchQueue.global().async { run("/usr/sbin/screencapture", ["-ic"]) }
    }

    /// Opens a pane of System Settings -> Privacy & Security ("Accessibility", "ListenEvent", "Calendars"...).
    static func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: More actions

    private static func pop() { NSSound(named: "Pop")?.play() }

    static func clearClipboard() {
        NSPasteboard.general.clearContents()
        pop()
    }

    static func screenshotToDesktop() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Desktop"
        let path = desktop + "/ShakeDock \(f.string(from: Date())).png"
        DispatchQueue.global().async { run("/usr/sbin/screencapture", ["-i", path]) }
    }

    /// Politely asks the app you're in to quit (like Command-Q). It may ask to save first.
    static func quitFrontmostApp() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.bundleIdentifier != "com.apple.finder" else {
            NSSound.beep()
            return
        }
        let name = app.localizedName ?? "the app"
        _ = app.terminate()
        ToastCenter.shared.show(title: "Quit \(name)", subtitle: "Asked it to close. It may ask to save first.",
                                symbol: "power", duration: 2.5)
    }

    static func forceQuitWindow() {
        osaAsync("tell application \"System Events\" to key code 53 using {command down, option down}")
    }

    static func open(path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSString(string: path).expandingTildeInPath))
    }
}

// MARK: - Apple Music

enum MusicApp {
    static let bundleID = "com.apple.Music"

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    // These launch Music if it isn't open yet.
    static func playPause() { SystemControls.osaAsync("tell application \"Music\" to playpause") }
    static func next() { SystemControls.osaAsync("tell application \"Music\" to next track") }
    static func previous() { SystemControls.osaAsync("tell application \"Music\" to previous track") }

    static func replay() {
        guard isRunning else { return }
        SystemControls.osaAsync("tell application \"Music\" to set player position to 0")
    }

    static func toggleShuffle() {
        guard isRunning else { return }
        SystemControls.osaAsync("tell application \"Music\" to set shuffle enabled to not shuffle enabled")
    }

    static func fetchArtwork(artist: String, album: String) -> NSImage? {
        embeddedArtwork() ?? onlineArtwork(artist: artist, album: album)
    }

    static func cycleRepeat() {
        guard isRunning else { return }
        SystemControls.osaAsync("""
        tell application "Music"
            if song repeat is off then
                set song repeat to all
            else if song repeat is all then
                set song repeat to one
            else
                set song repeat to off
            end if
        end tell
        """)
    }

    static func revealCurrentTrack() {
        guard isRunning else { return }
        SystemControls.osaAsync("tell application \"Music\"\nactivate\nreveal current track\nend tell")
    }

    static func open() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Artwork embedded in the current track (works for library songs and most streamed ones).
    static func embeddedArtwork() -> NSImage? {
        let path = NSTemporaryDirectory() + "shakedock-art-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let script = """
        tell application "Music"
            set d to raw data of artwork 1 of current track
        end tell
        set f to open for access POSIX file "\(path)" with write permission
        try
            set eof f to 0
            write d to f
        end try
        close access f
        """
        SystemControls.osa(script)
        guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
        return NSImage(data: data)
    }

    /// Fallback: look the album up on Apple's public iTunes Search API.
    /// Fetches a URL, giving up after a few seconds instead of waiting on a slow connection.
    private static func fetch(_ url: URL, timeout: TimeInterval = 4) -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        final class Box { var data: Data?; let lock = NSLock() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { data, _, _ in
            box.lock.lock(); box.data = data; box.lock.unlock()
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 1) == .timedOut {
            task.cancel()
            return nil
        }
        box.lock.lock(); defer { box.lock.unlock() }
        return box.data
    }

    /// Percent-encodes one query value. `.alphanumerics` is not enough: it keeps accented letters,
    /// which `URL(string:)` rejects on macOS 13.
    static func queryEncode(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?/;:@$,")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func onlineArtwork(artist: String, album: String) -> NSImage? {
        let term = queryEncode("\(artist) \(album)")
        guard !term.isEmpty,
              let url = URL(string: "https://itunes.apple.com/search?term=\(term)&entity=album&limit=8"),
              let data = fetch(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return nil }
        let a = artist.lowercased(), b = album.lowercased()
        // Only accept a result that really is this album by this artist; a wrong cover is worse than none.
        let match = results.first { r in
            let ra = (r["artistName"] as? String ?? "").lowercased()
            let rb = (r["collectionName"] as? String ?? "").lowercased()
            let artistOK = a.isEmpty || ra.contains(a) || a.contains(ra)
            let albumOK = !b.isEmpty && (rb.contains(b) || b.contains(rb))
            return artistOK && albumOK
        }
        guard let first = match, let small = first["artworkUrl100"] as? String else { return nil }
        let big = small.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        guard let artURL = URL(string: big), let imgData = fetch(artURL) else { return nil }
        return NSImage(data: imgData)
    }
}

// MARK: - Now playing

final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()

    @Published var title = ""
    @Published var artist = ""
    @Published var album = ""
    @Published var isPlaying = false
    @Published var hasTrack = false
    @Published var art: NSImage?
    @Published var duration: Double = 0

    private var position: Double = 0
    private var sampledAt = Date()
    private var timer: Timer?
    private var artKey = ""
    private var busy = false

    /// 0...1 progress through the current song, smoothly extrapolated between polls.
    func progress(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        let p = position + (isPlaying ? date.timeIntervalSince(sampledAt) : 0)
        return min(max(p / duration, 0), 1)
    }

    func start() {
        refresh()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            defer { DispatchQueue.main.async { self.busy = false } }

            guard MusicApp.isRunning else {
                DispatchQueue.main.async {
                    self.hasTrack = false; self.isPlaying = false; self.art = nil
                    self.artKey = ""; self.duration = 0
                }
                return
            }

            let script = """
            tell application "Music"
                if player state is stopped then return "STOPPED"
                set t to current track
                return (name of t) & "|~|" & (artist of t) & "|~|" & (album of t) & "|~|" & (player state as text) & "|~|" & (player position as text) & "|~|" & (duration of t as text)
            end tell
            """
            let parts = SystemControls.osa(script).components(separatedBy: "|~|")
            guard parts.count == 6 else {
                DispatchQueue.main.async { self.hasTrack = false; self.isPlaying = false; self.duration = 0 }
                return
            }
            let title = parts[0], artist = parts[1], album = parts[2]
            let playing = parts[3] == "playing"
            let pos = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
            let dur = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0
            let key = "\(title)|\(artist)|\(album)"

            DispatchQueue.main.async {
                self.title = title; self.artist = artist; self.album = album
                self.isPlaying = playing; self.hasTrack = true
                self.position = pos; self.duration = dur; self.sampledAt = Date()
                if key != self.artKey {
                    self.artKey = key
                    self.art = nil
                    self.loadArt(artist: artist, album: album, key: key)
                }
            }
        }
    }

    private func loadArt(artist: String, album: String, key: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = MusicApp.fetchArtwork(artist: artist, album: album)
            DispatchQueue.main.async {
                guard let self = self, self.artKey == key else { return }
                self.art = image
            }
        }
    }
}
