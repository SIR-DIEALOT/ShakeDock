import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var observers: [NSObjectProtocol] = []
    private var radialPanel: FloatingPanel?
    private var radialModel: RadialModel?
    private var trayPanel: FloatingPanel?
    private var settingsWindow: NSWindow?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    private let detector = ShakeDetector()
    private var pollTimer: Timer?
    private var wasPressed = false
    private var dragStartChangeCount = 0
    private var lastToastKey = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        // Accessibility is needed for Lock Screen, Force Quit and keystroke items
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        TrayStore.shared.panelFrame = { [weak self] in
            guard let p = self?.trayPanel, p.isVisible else { return nil }
            return p.frame
        }

        SearchIndex.warm()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { Updater.shared.checkInBackgroundIfDue() }
        KeyMouse.shared.start()
        Pomodoro.shared.onChange = { [weak self] in self?.updateStatusTitle() }
        AutoClicker.shared.onChange = { [weak self] in self?.updateStatusTitle() }

        AppHost.shared.host = RadialHost(
            close: { [weak self] in self?.hideRadial() },
            openTray: { [weak self] in self?.showTray(at: NSEvent.mouseLocation) },
            openSettings: { [weak self] in self?.showSettings() })
        AppHost.shared.openRing = { [weak self] in self?.showRadial(ring: "main", at: NSEvent.mouseLocation) }

        HotkeyManager.shared.onHotkey = { [weak self] ringID in
            if ringID == "autoclick" { AutoClicker.shared.toggle(); return }
            self?.showRadial(ring: ringID, at: NSEvent.mouseLocation)
        }
        registerHotkeys()
        observers.append(NotificationCenter.default.addObserver(forName: .shakeConfigChanged, object: nil, queue: .main) { [weak self] _ in
            self?.registerHotkeys()
        })

        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] note in
            self?.musicChanged(note)
        })

        // Polling the cursor works even while another app owns a drag session.
        startPolling(fast: true)
    }

    // The pointer is checked 90 times a second while you're moving it, and only about 12 times a
    // second once it has been still for a moment. This keeps the battery cost low when idle.
    private var fastPolling = true
    private var idleTicks = 0
    private var lastPollLocation = NSPoint.zero

    private func startPolling(fast: Bool) {
        pollTimer?.invalidate()
        fastPolling = fast
        let timer = Timer(timeInterval: fast ? 1.0 / 90.0 : 1.0 / 12.0, repeats: true) { [weak self] _ in self?.poll() }
        timer.tolerance = fast ? 0.002 : 0.03
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func adjustPollingRate(loc: NSPoint, pressed: Bool) {
        let held = NSEvent.modifierFlags.intersection([.control, .option, .shift, .command])
        let busy = pressed || !held.isEmpty || radialPanel != nil || loc != lastPollLocation
        lastPollLocation = loc
        if busy {
            idleTicks = 0
            if !fastPolling { startPolling(fast: true) }
        } else {
            idleTicks += 1
            if fastPolling && idleTicks > 45 { startPolling(fast: false) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AutoClicker.shared.stop(announce: false)       // never leave a mouse button held down
        TrayStore.shared.clear()
    }

    private func registerHotkeys() {
        var list = ConfigStore.shared.hotkeyList
        if let h = AutoClicker.shared.hotkey { list.append((ringID: "autoclick", hotkey: h)) }
        HotkeyManager.shared.register(list)
    }

    // MARK: Polling: shake detection + radial hover tracking

    private func poll() {
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        if pressed && !wasPressed { dragStartChangeCount = NSPasteboard(name: .drag).changeCount }
        wasPressed = pressed

        let loc = NSEvent.mouseLocation
        adjustPollingRate(loc: loc, pressed: pressed)

        if let panel = radialPanel, panel.isVisible, let model = radialModel {
            model.update(mouse: loc, center: NSPoint(x: panel.frame.midX, y: panel.frame.midY))
            _ = detector.feed(x: loc.x, time: ProcessInfo.processInfo.systemUptime)
            return
        }

        // Drawing a shape (hold the draw keys) pauses shake detection
        let held = NSEvent.modifierFlags.intersection([.control, .option, .shift, .command])
        if ShapeDrawer.shared.tick(loc: loc, held: held, pressed: pressed) { return }

        guard detector.feed(x: loc.x, time: ProcessInfo.processInfo.systemUptime) else { return }

        if pressed {
            if isTrayDrag() { showTray(at: loc) }
        } else {
            if frontmostIsExcluded() { return }
            let ring = ConfigStore.shared.ringID(forFlags: NSEvent.modifierFlags)
            showRadial(ring: ring, at: loc)
        }
    }

    private func frontmostIsExcluded() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return AppState.shared.excluded.contains { $0.bundleID == id }
    }

    /// A drag of files, images, links or text.
    private func isTrayDrag() -> Bool {
        let pb = NSPasteboard(name: .drag)
        guard pb.changeCount != dragStartChangeCount else { return false }
        return pb.canReadObject(forClasses: [NSURL.self, NSImage.self, NSString.self], options: nil)
    }

    // MARK: Song-change popup

    private func musicChanged(_ note: Notification) {
        guard AppState.shared.songPopup, radialPanel == nil, let info = note.userInfo else { return }
        let state = info["Player State"] as? String
        if state != "Playing" {
            if state == "Stopped" { lastToastKey = "" }
            return
        }
        let title = info["Name"] as? String ?? ""
        let artist = info["Artist"] as? String ?? ""
        let album = info["Album"] as? String ?? ""
        guard !title.isEmpty else { return }
        let key = "\(title)|\(artist)|\(album)"
        guard key != lastToastKey else { return }
        lastToastKey = key

        ToastCenter.shared.show(title: title,
                                subtitle: artist.isEmpty ? album : "\(artist) — \(album)",
                                symbol: "music.note")
        DispatchQueue.global(qos: .userInitiated).async {
            let img = MusicApp.fetchArtwork(artist: artist, album: album)
            DispatchQueue.main.async {
                if self.lastToastKey == key { ToastCenter.shared.updateImage(img) }
            }
        }
    }

    // MARK: Panels

    private func makePanel<V: View>(_ root: V, size: NSSize) -> FloatingPanel {
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
        panel.contentView = host
        return panel
    }

    /// Centres the panel on `point` (kept on screen) and returns the panel's centre.
    @discardableResult
    private func place(_ panel: NSPanel, centeredOn point: NSPoint) -> NSPoint {
        let size = panel.frame.size
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) || point.y == $0.frame.maxY && point.x >= $0.frame.minX && point.x <= $0.frame.maxX } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            origin.x = min(max(origin.x, vf.minX + 4), vf.maxX - size.width - 4)
            origin.y = min(max(origin.y, vf.minY + 4), vf.maxY - size.height - 4)
        }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        return NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }

    private func warpCursor(to p: NSPoint) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: p.x, y: primaryHeight - p.y))
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    // MARK: Radial menu

    private func showRadial(ring: String, at point: NSPoint, grabSelection: Bool = true) {
        hideRadial()
        let scale = CGFloat(AppState.shared.ringScale)
        let host = RadialHost(
            close: { [weak self] in self?.hideRadial() },
            openTray: { [weak self] in self?.showTray(at: NSEvent.mouseLocation) },
            openSettings: { [weak self] in self?.showSettings() })
        let model = RadialModel(host: host, ringID: ring, scale: scale)
        radialModel = model

        let panel = makePanel(RadialView(model: model, scale: scale),
                              size: NSSize(width: 520 * scale, height: 520 * scale))
        panel.level = .popUpMenu
        panel.isMovableByWindowBackground = false     // the ring should never be dragged by accident
        radialPanel = panel

        let center = place(panel, centeredOn: point)
        // If the ring had to slide to stay on screen, move the cursor to its middle.
        if hypot(center.x - point.x, center.y - point.y) > 1 { warpCursor(to: center) }

        NowPlaying.shared.start()

        // Typing goes to the ring's search. The panel becomes the key window without activating
        // ShakeDock, so the app you were in stays frontmost.
        // Read any selected text first, while the app you were in still has the keyboard; then take focus for typing.
        if grabSelection && AppState.shared.selectionActions {
            SelectionReader.grab(allowCopyFallback: AppState.shared.selectionByCopy) { [weak self] text in
                guard let self = self, self.radialModel === model else { return }
                AppHost.shared.selection = text
                model.refreshRoot()
                if AppState.shared.typeToSearch { self.radialPanel?.makeKey() }
            }
        } else if AppState.shared.typeToSearch {
            panel.makeKey()
        }

        // Clicks inside the ring choose; clicks anywhere else dismiss; keys feed the search.
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self = self, let p = self.radialPanel, event.window === p else { return event }
            switch event.type {
            case .keyDown:
                return (self.radialModel?.handleKey(event) ?? false) ? nil : event
            case .rightMouseDown:
                self.hideRadial()
                return nil
            default:
                self.radialModel?.click()
                return nil
            }
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let p = self?.radialPanel else { return }
            if !p.frame.contains(NSEvent.mouseLocation) { self?.hideRadial() }
        }
    }

    private func hideRadial() {
        AppHost.shared.selection = nil
        if let closing = radialPanel {
            if Motion.enabled {
                closing.ignoresMouseEvents = true
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.12
                    closing.animator().alphaValue = 0
                }, completionHandler: { closing.orderOut(nil) })
            } else {
                closing.orderOut(nil)
            }
        }
        radialPanel = nil
        radialModel = nil
        NowPlaying.shared.stop()
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
    }

    // MARK: Tray

    private func showTray(at point: NSPoint) {
        hideRadial()
        if trayPanel == nil {
            trayPanel = makePanel(TrayView(close: { [weak self] in self?.hideTray() }),
                                  size: NSSize(width: 380, height: 440))
        }
        if let panel = trayPanel { place(panel, centeredOn: point) }
    }

    private func hideTray() { trayPanel?.orderOut(nil) }

    // MARK: Settings

    private func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "ShakeDock Settings"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.contentMinSize = NSSize(width: 920, height: 640)
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("ShakeDockSettings")
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Menu bar item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "hand.wave.fill", accessibilityDescription: "ShakeDock")
        statusItem?.button?.imagePosition = .imageLeft
        let menu = NSMenu()
        menu.addItem(withTitle: "Show Radial Menu", action: #selector(radialFromStatus), keyEquivalent: "")
        menu.addItem(withTitle: "Show Tray", action: #selector(trayFromStatus), keyEquivalent: "")
        menu.addItem(withTitle: "Start / Stop Auto Clicker", action: #selector(autoClickFromStatus), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(settingsFromStatus), keyEquivalent: ",")
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkUpdatesFromStatus), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit ShakeDock", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        statusItem?.menu = menu
    }

    private func updateStatusTitle() {
        var title = Pomodoro.shared.statusTitle
        if AutoClicker.shared.isRunning { title += " ● auto-click" }
        statusItem?.button?.title = title
    }

    @objc private func checkUpdatesFromStatus() { Updater.shared.check(userInitiated: true) }
    @objc private func autoClickFromStatus() { AutoClicker.shared.toggle() }
    @objc private func radialFromStatus() { showRadial(ring: "main", at: centerOfMainScreen()) }
    @objc private func trayFromStatus() { showTray(at: centerOfMainScreen()) }
    @objc private func settingsFromStatus() { showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func centerOfMainScreen() -> NSPoint {
        let f = NSScreen.main?.visibleFrame ?? .zero
        return NSPoint(x: f.midX, y: f.midY)
    }
}
