import SwiftUI
import AppKit
import ApplicationServices

struct KeyRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var bundleID: String          // "*" = any app
    var name: String
    var key: String = "."
    var command = false
    var option = true
    var control = false
    var shift = false
    var action: String = "right"  // right, left, double, middle
}

/// Turns chosen keys into mouse clicks at the pointer position, per app.
/// Uses an event tap, so it needs Accessibility + Input Monitoring.
final class KeyMouse: ObservableObject {
    static let shared = KeyMouse()

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "keyMouseEnabled"); refresh() }
    }
    @Published var rules: [KeyRule] {
        didSet {
            if let data = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(data, forKey: "keyMouseRules") }
            refresh()
        }
    }
    @Published var isActive = false
    @Published var accessibilityOK = false
    @Published var inputMonitoringOK = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowed: [Int: KeyRule] = [:]     // key code -> rule used on key-down, for the matching key-up
    private var timer: Timer?

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "keyMouseEnabled") as? Bool ?? false
        if let data = d.data(forKey: "keyMouseRules"),
           let list = try? JSONDecoder().decode([KeyRule].self, from: data) { rules = list } else { rules = [] }
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        // Re-check regularly so it switches on as soon as permissions are granted.
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        let ax = AXIsProcessTrusted()
        let im = CGPreflightListenEventAccess()
        if accessibilityOK != ax { accessibilityOK = ax }
        if inputMonitoringOK != im { inputMonitoringOK = im }

        if enabled && !rules.isEmpty {
            // Only try once both permissions are there; retrying without them can re-trigger system prompts.
            if tap == nil && ax && im { installTap() }
        } else if tap != nil {
            removeTap()
        }
        let active = tap != nil
        if isActive != active { isActive = active }
    }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        SystemControls.openPrivacy("Accessibility")
    }

    static func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        SystemControls.openPrivacy("ListenEvent")
    }

    func addRule(bundleID: String, name: String) {
        rules.append(KeyRule(bundleID: bundleID, name: name))
    }

    // MARK: Event tap

    private func installTap() {
        let mask = (CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue))
                 | (CGEventMask(1) << CGEventMask(CGEventType.keyUp.rawValue))
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: keyMouseCallback, userInfo: nil) else { return }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func removeTap() {
        // let go of any mouse button we're holding down, so nothing stays stuck
        let held = Array(swallowed.values)
        swallowed.removeAll()
        for rule in held { post(rule, down: false) }
        if let t = tap {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
        }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func reenable() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
    }

    /// Returns true when the event was consumed.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyUp {
            guard let rule = swallowed.removeValue(forKey: code) else { return false }
            post(rule, down: false)
            return true
        }
        guard type == .keyDown else { return false }
        if swallowed[code] != nil { return true }          // auto-repeat of a key we're holding

        guard let rule = match(code: code, flags: event.flags) else { return false }
        swallowed[code] = rule
        post(rule, down: true)
        return true
    }

    private func match(code: Int, flags: CGEventFlags) -> KeyRule? {
        let cmd = flags.contains(.maskCommand)
        let opt = flags.contains(.maskAlternate)
        let ctl = flags.contains(.maskControl)
        let sft = flags.contains(.maskShift)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        func fits(_ r: KeyRule) -> Bool {
            guard let k = Hotkey(key: r.key).keyCode, Int(k) == code else { return false }
            return r.command == cmd && r.option == opt && r.control == ctl && r.shift == sft
        }
        if let f = front, let r = rules.first(where: { $0.bundleID == f && fits($0) }) { return r }
        return rules.first { $0.bundleID == "*" && fits($0) }
    }

    /// The pointer position in the coordinates mouse events use (origin at the top-left of the main display).
    private func currentMouseInEventSpace() -> CGPoint {
        let p = NSEvent.mouseLocation
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: height - p.y)
    }

    private func post(_ rule: KeyRule, down: Bool) {
        let loc = CGEvent(source: nil)?.location ?? currentMouseInEventSpace()
        let src = CGEventSource(stateID: .hidSystemState)

        func send(_ type: CGEventType, _ button: CGMouseButton, click: Int64) {
            let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: loc, mouseButton: button)
            e?.setIntegerValueField(.mouseEventClickState, value: click)
            e?.post(tap: .cghidEventTap)
        }

        switch rule.action {
        case "left":
            send(down ? .leftMouseDown : .leftMouseUp, .left, click: 1)
        case "double":
            if down {
                send(.leftMouseDown, .left, click: 1)
                send(.leftMouseUp, .left, click: 1)
                send(.leftMouseDown, .left, click: 2)
            } else {
                send(.leftMouseUp, .left, click: 2)
            }
        case "middle":
            send(down ? .otherMouseDown : .otherMouseUp, .center, click: 1)
        default:
            send(down ? .rightMouseDown : .rightMouseUp, .right, click: 1)
        }
    }
}

private func keyMouseCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        KeyMouse.shared.reenable()
        return Unmanaged.passUnretained(event)
    default:
        return KeyMouse.shared.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
    }
}
