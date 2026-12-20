import AppKit
import CryptoKit

/// Looks for a newer ShakeDock on the project's GitHub Releases page and can install it in place,
/// so people never have to download a new DMG by hand.
///
/// The release workflow writes the repository name into Info.plist (key `ShakeDockUpdateRepo`).
/// A build without that key (for example one you made on your own Mac) has updating switched off.
final class Updater {
    static let shared = Updater()
    private init() {}

    private struct Release {
        let version: String
        let notes: String
        let pageURL: URL?
        let dmgURL: URL
        let shaURL: URL?
    }

    private var busy = false

    // MARK: Info about this build

    static var repo: String? {
        guard let r = Bundle.main.object(forInfoDictionaryKey: "ShakeDockUpdateRepo") as? String,
              r.split(separator: "/").count == 2 else { return nil }
        return r
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var isConfigured: Bool { Updater.repo != nil }

    // MARK: Checking

    /// Called a few seconds after launch. Quiet unless there is something new, and at most once a day.
    func checkInBackgroundIfDue() {
        guard isConfigured, AppState.shared.autoUpdate else { return }
        let last = UserDefaults.standard.double(forKey: "lastUpdateCheck")
        guard Date().timeIntervalSince1970 - last > 24 * 3600 else { return }
        check(userInitiated: false)
    }

    /// `userInitiated` also reports "you're up to date" and any errors.
    func check(userInitiated: Bool) {
        guard !busy else { return }
        guard let repo = Updater.repo,
              let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            if userInitiated {
                alert("Updates aren't set up in this build",
                      "This copy of ShakeDock was built locally. Downloaded releases check for updates automatically.")
            }
            return
        }
        busy = true
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ShakeDock/\(Updater.currentVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                guard error == nil, let data = data,
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let release = Updater.parse(data) else {
                    if userInitiated { self.alert("Couldn't check for updates", "Check your internet connection and try again.") }
                    return
                }
                if Updater.isNewer(release.version, than: Updater.currentVersion) {
                    if userInitiated || UserDefaults.standard.string(forKey: "skippedUpdate") != release.version {
                        self.offer(release)
                    }
                } else if userInitiated {
                    self.alert("You're up to date", "ShakeDock \(Updater.currentVersion) is the newest version.")
                }
            }
        }.resume()
    }

    private static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        func asset(_ matches: (String) -> Bool) -> URL? {
            for a in assets {
                if let name = a["name"] as? String, matches(name),
                   let s = a["browser_download_url"] as? String, let u = URL(string: s) { return u }
            }
            return nil
        }
        guard let dmg = asset({ $0.hasSuffix(".dmg") }) else { return nil }
        return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                       notes: json["body"] as? String ?? "",
                       pageURL: (json["html_url"] as? String).flatMap(URL.init(string:)),
                       dmgURL: dmg,
                       shaURL: asset({ $0.hasSuffix(".dmg.sha256") }))
    }

    /// 1.10 is newer than 1.9; a missing part counts as 0.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                .split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: Asking the person

    private func offer(_ release: Release) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "ShakeDock \(release.version) is available"
        let notes = String(release.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        a.informativeText = "You have \(Updater.currentVersion)." + (notes.isEmpty ? "" : "\n\n" + notes)
        a.addButton(withTitle: "Install and Restart")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "Skip This Version")
        switch a.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertThirdButtonReturn: UserDefaults.standard.set(release.version, forKey: "skippedUpdate")
        default: break
        }
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Installing

    private func install(_ release: Release) {
        let appPath = Bundle.main.bundlePath
        let parent = (appPath as NSString).deletingLastPathComponent
        guard appPath.hasSuffix(".app"), FileManager.default.isWritableFile(atPath: parent),
              release.shaURL != nil else {
            // Can't replace ourselves (or can't verify the download): send them to the download page instead.
            if let page = release.pageURL { NSWorkspace.shared.open(page) }
            return
        }
        busy = true
        ToastCenter.shared.show(title: "Downloading ShakeDock \(release.version)…", subtitle: "It will restart when ready.",
                                symbol: "arrow.down.circle.fill", duration: 4)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Updater.download(release, appPath: appPath)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                switch result {
                case .success:
                    NSApp.terminate(nil)            // the helper script swaps the app once we've quit
                case .failure(let message):
                    self.alert("The update couldn't be installed", message + "\n\nYour current version is untouched.")
                    if let page = release.pageURL { NSWorkspace.shared.open(page) }
                }
            }
        }
    }

    private enum Outcome { case success, failure(String) }

    /// Runs off the main thread: download, check, unpack, then start the helper that swaps the app after we quit.
    private static func download(_ release: Release, appPath: String) -> Outcome {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("ShakeDockUpdate-\(UUID().uuidString)")
        do { try fm.createDirectory(at: work, withIntermediateDirectories: true) }
        catch { return .failure("Couldn't make a temporary folder.") }
        func fail(_ m: String) -> Outcome { try? fm.removeItem(at: work); return .failure(m) }

        // 1. download the DMG and its checksum
        guard let dmgTmp = fetch(release.dmgURL, timeout: 300) else { return fail("The download failed.") }
        let dmg = work.appendingPathComponent("update.dmg")
        do { try fm.moveItem(at: dmgTmp, to: dmg) } catch { return fail("Couldn't save the download.") }

        guard let shaURL = release.shaURL, let shaFile = fetch(shaURL, timeout: 30),
              let shaText = try? String(contentsOf: shaFile, encoding: .utf8),
              let expected = shaText.split(whereSeparator: { $0.isWhitespace }).first?.lowercased() else {
            return fail("The checksum file couldn't be downloaded.")
        }
        guard let data = try? Data(contentsOf: dmg, options: .mappedIfSafe) else { return fail("Couldn't read the download.") }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { return fail("The download is damaged (checksum mismatch).") }

        // 2. open the DMG, copy the app out
        let mount = work.appendingPathComponent("mnt")
        try? fm.createDirectory(at: mount, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noverify",
                                       "-mountpoint", mount.path, dmg.path]) == 0 else {
            return fail("The update disk image couldn't be opened.")
        }
        let newApp = work.appendingPathComponent("ShakeDock.app")
        let copied = run("/usr/bin/ditto", [mount.appendingPathComponent("ShakeDock.app").path, newApp.path]) == 0
        _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        guard copied else { return fail("The app couldn't be copied out of the disk image.") }

        // 3. make sure it really is ShakeDock and is intact
        let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
            return fail("The downloaded app isn't ShakeDock.")
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", newApp.path]) == 0 else {
            return fail("The downloaded app's signature is invalid.")
        }

        // 4. a helper that waits for us to quit, swaps the app, and starts it again
        let script = work.appendingPathComponent("replace.sh")
        let text = """
        #!/bin/bash
        PID="$1"; NEW="$2"; DEST="$3"
        for i in $(seq 1 100); do kill -0 "$PID" 2>/dev/null || break; sleep 0.2; done
        BACKUP="$DEST.old-$$"
        if mv "$DEST" "$BACKUP"; then
          if ditto "$NEW" "$DEST"; then
            xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
            rm -rf "$BACKUP"
          else
            rm -rf "$DEST"; mv "$BACKUP" "$DEST"
          fi
        fi
        open "$DEST"
        rm -rf "$(dirname "$NEW")"
        """
        do {
            try text.write(to: script, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch { return fail("Couldn't prepare the installer.") }

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/bash")
        helper.arguments = ["-c", "nohup /bin/bash \"$0\" \"$1\" \"$2\" \"$3\" >/dev/null 2>&1 &",
                            script.path, String(ProcessInfo.processInfo.processIdentifier), newApp.path, appPath]
        do { try helper.run() } catch { return fail("Couldn't start the installer.") }
        return .success
    }

    private static func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Blocking download to a temporary file.
    private static func fetch(_ url: URL, timeout: TimeInterval) -> URL? {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("ShakeDock/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var out: URL?
        let task = URLSession.shared.downloadTask(with: req) { tmp, response, _ in
            if let tmp = tmp, (response as? HTTPURLResponse)?.statusCode == 200 {
                // the system deletes `tmp` when this closure returns, so move it first
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent("sd-dl-\(UUID().uuidString)")
                if (try? FileManager.default.moveItem(at: tmp, to: keep)) != nil { out = keep }
            }
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + timeout + 5)
        return out
    }
}
