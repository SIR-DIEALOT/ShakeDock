import SwiftUI
import AppKit
import ApplicationServices

/// Clicks (or holds) the mouse button for you, wherever the pointer is, in whichever app is in front.
final class AutoClicker: ObservableObject {
    static let shared = AutoClicker()
    private let d = UserDefaults.standard

    // MARK: Settings

    /// "left", "right" or "middle"
    @Published var button: String { didSet { d.set(button, forKey: "acButton") } }
    /// "click", "double" or "hold"
    @Published var style: String { didSet { d.set(style, forKey: "acStyle") } }
    /// Seconds between clicks
    @Published var interval: Double {
        didSet {
            if interval < 0.01 { interval = 0.01; return }
            d.set(interval, forKey: "acInterval")
        }
    }
    /// 0...0.5: how much the gap varies at random, so it isn't perfectly regular
    @Published var variation: Double { didSet { d.set(variation, forKey: "acVariation") } }
    /// For "hold": how long to keep the button down each time. 0 = keep it down until you stop.
    @Published var holdSeconds: Double {
        didSet {
            if holdSeconds < 0 { holdSeconds = 0; return }
            d.set(holdSeconds, forKey: "acHold")
        }
    }
    @Published var maxClicks: Int { didSet { d.set(maxClicks, forKey: "acMaxClicks") } }
    @Published var maxMinutes: Int { didSet { d.set(maxMinutes, forKey: "acMaxMinutes") } }
    @Published var startDelay: Double { didSet { d.set(startDelay, forKey: "acDelay") } }
    @Published var stopOnAppSwitch: Bool { didSet { d.set(stopOnAppSwitch, forKey: "acStopSwitch") } }
    @Published var stopOnMouseMove: Bool { didSet { d.set(stopOnMouseMove, forKey: "acStopMove") } }
    @Published var hotkey: Hotkey? {
        didSet {
            d.set(try? JSONEncoder().encode(hotkey), forKey: "acHotkey")
            NotificationCenter.default.post(name: .shakeConfigChanged, object: nil)   // re-registers hotkeys
        }
    }

    // MARK: Live state

    @Published var isRunning = false
    @Published var clickCount = 0
    @Published var statusText = "Not running"
    var onChange: (() -> Void)?

    private var runButton = "left"
    private var runStyle = "click"
    private var work: DispatchWorkItem?
    private var generation = 0
    private var holdingDown = false
    private var startedPID: pid_t = 0
    private var startLocation = CGPoint.zero
    private var deadline: Date?
    private var keyMonitors: [Any] = []
    /// Esc is also polled directly: the global key monitor only works with Input Monitoring permission,
    /// and the emergency stop must work without it.
    private var escWatchdog: Timer?

    init() {
        let d = UserDefaults.standard
        button = d.string(forKey: "acButton") ?? "left"
        style = d.string(forKey: "acStyle") ?? "click"
        interval = max(0.01, d.object(forKey: "acInterval") as? Double ?? 1.0)
        variation = d.object(forKey: "acVariation") as? Double ?? 0
        holdSeconds = max(0, d.object(forKey: "acHold") as? Double ?? 0)
        maxClicks = d.object(forKey: "acMaxClicks") as? Int ?? 0
        maxMinutes = d.object(forKey: "acMaxMinutes") as? Int ?? 0
        startDelay = d.object(forKey: "acDelay") as? Double ?? 2
        stopOnAppSwitch = d.object(forKey: "acStopSwitch") as? Bool ?? true
        stopOnMouseMove = d.object(forKey: "acStopMove") as? Bool ?? false
        if let data = d.data(forKey: "acHotkey") {
            hotkey = try? JSONDecoder().decode(Hotkey.self, from: data)      // "null" means you turned it off
        } else {
            hotkey = Hotkey(key: "C", command: false, option: true, control: true, shift: true)
        }
    }

    // MARK: Start and stop

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    /// Starts clicking in whichever app is in front. `button` and `style` replace the saved choice for this run.
    func start(button: String? = nil, style: String? = nil) {
        if isRunning { stop(announce: false) }
        guard AXIsProcessTrusted() else {
            ToastCenter.shared.show(title: "Allow Accessibility to click for you",
                                    subtitle: "System Settings → Privacy & Security → Accessibility",
                                    symbol: "hand.raised.fill", duration: 5)
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            return
        }
        runButton = button ?? self.button
        runStyle = style ?? self.style
        generation += 1
        let gen = generation
        isRunning = true
        clickCount = 0
        installKeyMonitors()
        onChange?()
        if startDelay >= 0.5 { countdown(Int(startDelay.rounded()), gen) } else { begin(gen) }
    }

    func stop(reason: String = "Stopped", announce: Bool = true) {
        guard isRunning else { return }
        generation += 1                      // cancels anything still waiting
        work?.cancel()
        work = nil
        if holdingDown { post(down: false); holdingDown = false }
        isRunning = false
        statusText = "\(reason) · \(clickCount) click\(clickCount == 1 ? "" : "s")"
        removeKeyMonitors()
        onChange?()
        if announce {
            ToastCenter.shared.show(title: "Auto clicker stopped", subtitle: statusText,
                                    symbol: "hand.tap.fill", duration: 3)
        }
    }

    // MARK: Engine

    private func schedule(_ delay: TimeInterval, _ gen: Int, _ block: @escaping () -> Void) {
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.isRunning, self.generation == gen else { return }
            block()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func countdown(_ n: Int, _ gen: Int) {
        guard isRunning, gen == generation else { return }
        if n <= 0 { begin(gen); return }
        statusText = "Starting in \(n)…"
        ToastCenter.shared.show(title: "Auto clicker starts in \(n)",
                                subtitle: "Move the pointer to where you want to click. Esc cancels.",
                                symbol: "hand.tap.fill", duration: 1.2)
        schedule(1.0, gen) { [weak self] in self?.countdown(n - 1, gen) }
    }

    private func begin(_ gen: Int) {
        guard isRunning, gen == generation else { return }
        // "current app" means the app that is in front right now
        startedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        startLocation = pointer()
        deadline = maxMinutes > 0 ? Date().addingTimeInterval(Double(maxMinutes) * 60) : nil
        statusText = "Running"
        var stopHint = "Esc stops it"
        if let h = hotkey { stopHint = "\(h.label) or Esc stops it" }
        ToastCenter.shared.show(title: "Auto clicker on", subtitle: "\(summary) · \(stopHint)",
                                symbol: "hand.tap.fill", duration: 3.5)
        step(gen)
    }

    private func step(_ gen: Int) {
        guard isRunning, gen == generation else { return }
        if let reason = stopReason() { stop(reason: reason); return }

        switch runStyle {
        case "hold":
            if holdSeconds <= 0 {
                // keep the button down until you stop; just keep checking the stop conditions
                if !holdingDown {
                    post(down: true)
                    holdingDown = true
                    statusText = "Holding the \(runButton) button"
                }
                schedule(0.25, gen) { [weak self] in self?.step(gen) }
            } else {
                post(down: true)
                holdingDown = true
                schedule(holdSeconds, gen) { [weak self] in self?.endHold(gen) }
            }
        case "double":
            click(times: 2)
            finishClick(gen)
        default:
            click(times: 1)
            finishClick(gen)
        }
    }

    private func endHold(_ gen: Int) {
        if holdingDown { post(down: false); holdingDown = false }
        finishClick(gen)
    }

    private func finishClick(_ gen: Int) {
        clickCount += 1
        statusText = "Running · \(clickCount) click\(clickCount == 1 ? "" : "s")"
        if maxClicks > 0 && clickCount >= maxClicks {
            stop(reason: "Reached \(maxClicks) clicks")
            return
        }
        schedule(nextDelay(), gen) { [weak self] in self?.step(gen) }
    }

    private func nextDelay() -> TimeInterval {
        let v = max(0, min(variation, 0.5))
        let factor = v == 0 ? 1 : 1 + Double.random(in: -v...v)
        return max(0.005, interval * factor)
    }

    private func stopReason() -> String? {
        if let dl = deadline, Date() >= dl { return "Time limit reached" }
        if stopOnAppSwitch,
           let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != startedPID {
            return "You switched apps"
        }
        if stopOnMouseMove {
            let p = pointer()
            if hypot(p.x - startLocation.x, p.y - startLocation.y) > 8 { return "You moved the mouse" }
        }
        return nil
    }

    // MARK: Mouse events

    private func pointer() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func post(down: Bool, clickState: Int64 = 1) {
        let src = CGEventSource(stateID: .hidSystemState)
        let type: CGEventType
        let which: CGMouseButton
        switch runButton {
        case "right":
            type = down ? .rightMouseDown : .rightMouseUp
            which = .right
        case "middle":
            type = down ? .otherMouseDown : .otherMouseUp
            which = .center
        default:
            type = down ? .leftMouseDown : .leftMouseUp
            which = .left
        }
        let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: pointer(), mouseButton: which)
        e?.setIntegerValueField(.mouseEventClickState, value: clickState)
        e?.post(tap: .cghidEventTap)
    }

    private func click(times: Int) {
        for i in 1...max(1, times) {
            post(down: true, clickState: Int64(i))
            post(down: false, clickState: Int64(i))
        }
    }

    // MARK: Esc stops it from anywhere

    private func installKeyMonitors() {
        removeKeyMonitors()
        let t = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self = self, self.isRunning else { return }
            if CGEventSource.keyState(.combinedSessionState, key: 53) {      // Esc
                self.stop(reason: "Stopped with Esc")
            }
        }
        RunLoop.main.add(t, forMode: .common)
        escWatchdog = t
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.stop(reason: "Stopped with Esc") }
        }) { keyMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.stop(reason: "Stopped with Esc") }
            return e
        }) { keyMonitors.append(l) }
    }

    private func removeKeyMonitors() {
        escWatchdog?.invalidate()
        escWatchdog = nil
        for m in keyMonitors { NSEvent.removeMonitor(m) }
        keyMonitors.removeAll()
    }

    // MARK: Descriptions and ring items

    private func fmt(_ v: Double) -> String { String(format: "%g", v) }

    private var summary: String {
        switch runStyle {
        case "hold":
            return holdSeconds <= 0 ? "holding the \(runButton) button"
                : "\(runButton) button held \(fmt(holdSeconds)) s every \(fmt(interval)) s"
        case "double":
            return "double \(runButton)-click every \(fmt(interval)) s"
        default:
            return "\(runButton) click every \(fmt(interval)) s"
        }
    }

    func ringItems(host: RadialHost) -> [RadialItem] {
        var items: [RadialItem] = []
        let every = "every \(fmt(interval)) s"
        if isRunning {
            items.append(RadialItem(title: "Stop (\(clickCount) clicks)", symbol: "stop.fill",
                                    action: { AutoClicker.shared.stop() }))
        }
        items.append(RadialItem(title: "Left click \(every)", symbol: "hand.tap.fill",
                                action: { AutoClicker.shared.start(button: "left", style: "click") }))
        items.append(RadialItem(title: "Right click \(every)", symbol: "hand.tap",
                                action: { AutoClicker.shared.start(button: "right", style: "click") }))
        items.append(RadialItem(title: "Double-click \(every)", symbol: "hand.tap.fill",
                                action: { AutoClicker.shared.start(button: "left", style: "double") }))
        items.append(RadialItem(title: "Hold left button", symbol: "hand.raised.fill",
                                action: { AutoClicker.shared.start(button: "left", style: "hold") }))
        items.append(RadialItem(title: "Hold right button", symbol: "hand.raised",
                                action: { AutoClicker.shared.start(button: "right", style: "hold") }))
        items.append(RadialItem(title: "Use my settings", symbol: "slider.horizontal.3",
                                action: { AutoClicker.shared.start() }))
        items.append(RadialItem(title: "Auto clicker settings", symbol: "gearshape.fill", action: {
            SettingsNav.shared.tab = "autoclick"
            host.openSettings()
        }))
        return items
    }
}
