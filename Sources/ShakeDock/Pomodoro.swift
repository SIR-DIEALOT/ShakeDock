import AppKit

final class Pomodoro: ObservableObject {
    static let shared = Pomodoro()

    enum Phase { case idle, work, shortBreak, longBreak }

    @Published var phase: Phase = .idle
    @Published var remaining = 0          // seconds
    @Published var total = 0              // length of the current phase, seconds
    @Published var running = false
    @Published var completedWork = 0

    var onChange: (() -> Void)?
    private var timer: Timer?
    /// When the running phase ends. The time left is always worked out from this, so it stays right
    /// even if the Mac sleeps or the timer is delayed.
    private var endDate: Date?

    /// 0...1 through the current phase.
    var progress: Double { total > 0 ? min(max(1 - Double(remaining) / Double(total), 0), 1) : 0 }

    var statusTitle: String {
        guard phase != .idle else { return "" }
        let m = remaining / 60, s = remaining % 60
        let icon = phase == .work ? "🍅" : "☕"
        return " \(icon) \(String(format: "%02d:%02d", m, s))\(running ? "" : " ⏸")"
    }

    private func minutes(_ p: Phase) -> Int {
        let s = AppState.shared
        switch p {
        case .work: return s.workMinutes
        case .shortBreak: return s.shortBreakMinutes
        case .longBreak: return s.longBreakMinutes
        case .idle: return 0
        }
    }

    func start() {
        if phase == .idle { begin(.work) } else { resume() }
    }

    func toggle() {
        if phase == .idle { start() } else if running { pause() } else { resume() }
    }

    func pause() {
        if running, let end = endDate { remaining = max(0, Int(ceil(end.timeIntervalSinceNow))) }
        running = false
        endDate = nil
        stopTimer()
        onChange?()
    }

    func resume() {
        running = true
        endDate = Date().addingTimeInterval(Double(remaining))
        startTimer()
        onChange?()
    }

    func stopAndReset() {
        stopTimer()
        running = false
        endDate = nil
        phase = .idle
        remaining = 0
        total = 0
        completedWork = 0
        onChange?()
    }

    func skip() { finishPhase(playSound: false, completed: false) }

    private func begin(_ p: Phase) {
        phase = p
        remaining = minutes(p) * 60
        total = remaining
        running = true
        endDate = Date().addingTimeInterval(Double(remaining))
        startTimer()
        onChange?()
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    private func tick() {
        guard running, let end = endDate else { return }
        let left = Int(ceil(end.timeIntervalSinceNow))
        if left <= 0 {
            remaining = 0
            finishPhase(playSound: true, completed: true)
        } else {
            if left != remaining { remaining = left }
            onChange?()
        }
    }

    private func finishPhase(playSound: Bool, completed: Bool) {
        let wasWork = phase == .work
        let wasRunning = running
        if playSound { NSSound(named: "Glass")?.play() }
        // a skipped focus session is not a finished one
        if wasWork && completed { completedWork += 1 }
        let cycles = max(1, AppState.shared.cyclesBeforeLong)
        let next: Phase = wasWork ? ((completedWork % cycles == 0 && completedWork > 0) ? .longBreak : .shortBreak) : .work

        if playSound {
            let mins = minutes(next)
            ToastCenter.shared.show(
                title: wasWork ? "Focus session done" : "Break over",
                subtitle: next == .work ? "Time to focus for \(mins) min" : "Take a \(mins) min break",
                symbol: wasWork ? "cup.and.saucer.fill" : "brain.head.profile",
                duration: 5)
        }
        begin(next)
        // skipping while paused must leave the timer paused
        if !wasRunning && !playSound { pause() }
    }

    /// Items shown when the Pomodoro ring opens (depends on the current state).
    func menuItems() -> [RadialItem] {
        var list: [RadialItem] = []
        let me = Pomodoro.shared
        switch phase {
        case .idle:
            list.append(RadialItem(title: "Start Focus", symbol: "play.fill", action: { me.start() }))
        default:
            if running {
                list.append(RadialItem(title: "Pause", symbol: "pause.fill", action: { me.pause() }))
            } else {
                list.append(RadialItem(title: "Resume", symbol: "play.fill", action: { me.resume() }))
            }
            list.append(RadialItem(title: "Skip", symbol: "forward.end.fill", action: { me.skip() }))
            list.append(RadialItem(title: "Stop", symbol: "stop.fill", action: { me.stopAndReset() }))
        }
        return list
    }
}
