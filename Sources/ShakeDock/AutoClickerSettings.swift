import SwiftUI
import AppKit

struct AutoClickerTab: View {
    @ObservedObject var ac = AutoClicker.shared

    private let presets: [Double] = [0.1, 0.5, 1, 2, 5, 10, 30, 60]

    var body: some View {
        PageScroll {
            Card("Auto clicker") {
                HStack(spacing: 12) {
                    Button(ac.isRunning ? "Stop" : "Start") { ac.toggle() }
                        .buttonStyle(.borderedProminent)
                        .tint(ac.isRunning ? Color.red : AppState.shared.accentColor)
                        .keyboardShortcut(.defaultAction)
                    Text(ac.statusText).foregroundStyle(.secondary)
                    Spacer()
                }
                Text("It clicks wherever the pointer is, in whichever app is in front. There is no app to pick: switch to the app you want, then start it (from here, the ring, or the shortcut below).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("What to click") {
                Picker("Button", selection: $ac.button) {
                    Text("Left").tag("left")
                    Text("Right").tag("right")
                    Text("Middle").tag("middle")
                }
                .pickerStyle(.segmented)

                Picker("Style", selection: $ac.style) {
                    Text("Click").tag("click")
                    Text("Double-click").tag("double")
                    Text("Hold").tag("hold")
                }
                .pickerStyle(.segmented)

                if ac.style == "hold" {
                    HStack {
                        Text("Hold for")
                        TextField("seconds", value: $ac.holdSeconds, format: .number)
                            .frame(width: 70).textFieldStyle(.roundedBorder)
                        Text("seconds each time")
                        Spacer()
                    }
                    Text(ac.holdSeconds <= 0
                         ? "0 means the button stays down until you stop it."
                         : "It presses and holds for that long, lets go, waits the time below, then does it again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Card("How often") {
                HStack {
                    Text(ac.style == "hold" && ac.holdSeconds > 0 ? "Wait" : "Every")
                    TextField("seconds", value: $ac.interval, format: .number)
                        .frame(width: 80).textFieldStyle(.roundedBorder)
                    Text("seconds")
                    Stepper("", value: $ac.interval, in: 0.01...3600, step: ac.interval >= 10 ? 5 : (ac.interval >= 1 ? 0.5 : 0.05))
                        .labelsHidden()
                    Spacer()
                }
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { p in
                        Button(String(format: "%g", p)) { ac.interval = p }
                            .buttonStyle(.bordered)
                    }
                }
                HStack {
                    Text("Random variation")
                    Slider(value: $ac.variation, in: 0...0.5)
                    Text("±\(Int(ac.variation * 100))%").monospacedDigit().frame(width: 50, alignment: .trailing)
                }
                Text("Variation makes the gap a little different each time, so it isn't perfectly regular.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("When to stop") {
                Toggle("Stop if I switch to another app", isOn: $ac.stopOnAppSwitch)
                Toggle("Stop if I move the mouse", isOn: $ac.stopOnMouseMove)
                Stepper(ac.maxClicks == 0 ? "Keep going until I stop it" : "Stop after \(ac.maxClicks) clicks",
                        value: $ac.maxClicks, in: 0...100000, step: 10)
                Stepper(ac.maxMinutes == 0 ? "No time limit" : "Stop after \(ac.maxMinutes) minute\(ac.maxMinutes == 1 ? "" : "s")",
                        value: $ac.maxMinutes, in: 0...600, step: 1)
                HStack {
                    Text("Start delay")
                    Slider(value: $ac.startDelay, in: 0...10, step: 1)
                    Text(ac.startDelay < 1 ? "none" : "\(Int(ac.startDelay)) s").frame(width: 50, alignment: .trailing)
                }
                Text("The delay gives you time to move the pointer to the right spot. Esc always stops it.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Shortcut") {
                HotkeyEditor(hotkey: $ac.hotkey)
                Text("Press it once to start and again to stop, from any app. It's also in the menu bar and in the ring (Tools → Auto Clicker).")
                    .font(.caption).foregroundStyle(.secondary)
                Text("The auto clicker needs Accessibility permission, the same as pasting from history.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
