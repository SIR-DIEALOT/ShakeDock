import AppKit

/// Detects a left-right mouse "shake": several quick direction reversals, each with a decent swing.
final class ShakeDetector {
    private var lastX: CGFloat?
    private var dir = 0
    private var anchor: CGFloat = 0
    private var extreme: CGFloat = 0
    private var stamps: [TimeInterval] = []
    private var cooldownUntil: TimeInterval = 0

    private let window: TimeInterval = 0.8

    /// Feed the current mouse x each tick. Returns true when a shake is recognised.
    func feed(x: CGFloat, time: TimeInterval) -> Bool {
        defer { lastX = x }
        guard let last = lastX else { anchor = x; extreme = x; return false }

        let dx = x - last
        guard abs(dx) > 1.5 else { return false }
        let newDir = dx > 0 ? 1 : -1

        if dir == 0 { dir = newDir; extreme = x; return false }
        if newDir == dir { extreme = x; return false }

        // Direction flipped
        if abs(extreme - anchor) >= AppState.shared.minSwing { stamps.append(time) }
        anchor = extreme
        dir = newDir
        extreme = x

        stamps.removeAll { time - $0 > window }
        if stamps.count >= AppState.shared.reversalsNeeded && time > cooldownUntil {
            stamps.removeAll()
            cooldownUntil = time + 1.0
            return true
        }
        return false
    }
}
