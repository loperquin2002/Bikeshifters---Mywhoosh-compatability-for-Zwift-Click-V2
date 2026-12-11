import AppKit
import SwiftUI
import BikeShiftersCore

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            ControllerTab()
                .tabItem { Label("Controller", systemImage: "dot.radiowaves.left.and.right") }
            MappingTab()
                .tabItem { Label("Buttons", systemImage: "keyboard") }
            TrainerTab()
                .tabItem { Label("Trainer", systemImage: "figure.indoor.cycle") }
            LogTab()
                .tabItem { Label("Log", systemImage: "list.bullet.rectangle") }
        }
        .padding()
        .frame(minWidth: 560, minHeight: 520)
    }
}

// MARK: - Controller

private struct ControllerTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var controller = model.controller

        Form {
            if model.profile.outputMode == .keystrokes, !model.accessibilityTrusted {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Device Control and Data Access needed").bold()
                            Text("Only keystroke mode needs it. Older macOS versions call it Accessibility.")
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Button("Grant Access…") { model.requestAccessibility() }
                }
            }

            Section("Status") {
                LabeledContent("Bluetooth", value: controller.statusText)
                if let battery = controller.batteryLevel {
                    LabeledContent("Battery", value: "\(battery)%")
                }
                Toggle("Send button presses", isOn: $model.isEnabled)
            }

            Section {
                Picker("Send using", selection: $model.profile.outputMode) {
                    ForEach(OutputMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if model.profile.outputMode == .openBikeControl {
                    LabeledContent("MyWhoosh", value: model.appConnectionText)
                    LabeledContent("Test") {
                        HStack {
                            Button("Shift down") { model.test(.shiftDown) }
                            Button("Shift up") { model.test(.shiftUp) }
                        }
                        .disabled(!model.server.isConnected)
                    }
                }
            } header: {
                Text("MyWhoosh")
            } footer: {
                Text(model.profile.outputMode == .openBikeControl
                     ? "In MyWhoosh, open Device Connection, click the handlebar icon at the top right and choose Yes. " +
                       "macOS may ask for Local Network access. No Device Control and Data Access is needed."
                     : "Types keys into the app in front. Works with any app, but needs Device Control and Data Access.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                if controller.sortedDevices.isEmpty {
                    Text(controller.isScanning
                         ? "Searching… press any button on each Click puck to wake it."
                         : "No controllers found yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(controller.sortedDevices) { device in
                    DeviceRow(device: device)
                }
            } header: {
                HStack {
                    Text("Devices")
                    Spacer()
                    if controller.isScanning {
                        ProgressView().controlSize(.small)
                        Button("Stop") { controller.stopScanning() }
                    } else {
                        Button("Scan") { controller.startScanning() }
                    }
                }
            } footer: {
                Text("A Zwift Click v2 appears as two devices – one per puck. Zwift locks the left puck to its own app; " +
                     "if it doesn't respond, open Zwift once with the Click connected (unlock lasts about 24 h) and pick " +
                     "“Unlocked by Zwift app” below, or use only the right puck.")
                    .foregroundStyle(.secondary)
            }

            Section("Connection") {
                Toggle("Connect automatically", isOn: $controller.autoConnect)
                Picker("Handshake", selection: $controller.handshakeMode) {
                    ForEach(ZwiftProtocol.HandshakeMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                Button("Re-send handshake") { controller.resendHandshake() }
                    .disabled(!controller.isConnected && controller.devices.values.allSatisfy { $0.status == .discovered })
            }
        }
        .formStyle(.grouped)
    }
}

private struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    let device: ZwiftClickManager.Device

    var body: some View {
        HStack {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading) {
                Text(device.label)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let battery = device.battery {
                Text("\(battery)%").monospacedDigit().foregroundStyle(.secondary)
            }
            switch device.status {
            case .discovered:
                Button("Connect") { model.controller.connect(device.id) }
            default:
                Button("Disconnect") { model.controller.disconnect(device.id) }
            }
            Menu {
                Button("Forget", role: .destructive) { model.controller.forget(device.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private var statusText: String {
        switch device.status {
        case .discovered: device.rssi == 0 ? "Known device" : "Signal \(device.rssi) dBm"
        case .connecting: "Connecting…"
        case .settingUp: "Setting up…"
        case .connected: "Connected"
        }
    }

    private var icon: String {
        device.status == .connected ? "checkmark.circle.fill" : "circle.dashed"
    }

    private var color: Color {
        switch device.status {
        case .connected: .green
        case .discovered: .secondary
        default: .orange
        }
    }
}

// MARK: - Buttons

private struct MappingTab: View {
    @Environment(AppModel.self) private var model
    // `State` used as a plain wrapper type (not `@State`), so this builds without Xcode's macro plugin.
    private let showAllButtons = State(initialValue: false)

    private var buttons: [ControllerButton] {
        showAllButtons.wrappedValue ? ControllerButton.allCases : ControllerButton.clickV2Buttons
    }

    private var isDirect: Bool { model.profile.outputMode == .openBikeControl }

    var body: some View {
        @Bindable var model = model

        Form {
            Section {
                ForEach(buttons, id: \.self) { button in
                    MappingRow(button: button, isPressed: model.pressedButtons.contains(button))
                }
            } header: {
                HStack {
                    Text(isDirect ? "Button → MyWhoosh action" : "Button → Key")
                    Spacer()
                    Toggle("Show Ride / Click v1 buttons", isOn: showAllButtons.projectedValue)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            } footer: {
                Text("Press a button on the controller to see it light up. " +
                     (isDirect ? "" : "Click a key field, then press the key combination to send. ") +
                     "Tap = once, Hold = held with the button (steering), Repeat = keeps shifting while held.")
                    .foregroundStyle(.secondary)
            }

            if !isDirect {
                Section("Target app") {
                    Toggle("Only send keys when the target app is in front", isOn: $model.profile.onlyWhenTargetFrontmost)
                    TextField("App name contains", text: $model.profile.targetAppName)
                        .disabled(!model.profile.onlyWhenTargetFrontmost)
                }
            }

            Section("Repeat") {
                Stepper("Repeat starts after \(model.profile.repeatDelayMs) ms",
                        value: $model.profile.repeatDelayMs, in: 100...2000, step: 50)
                Stepper("Repeat every \(model.profile.repeatIntervalMs) ms",
                        value: $model.profile.repeatIntervalMs, in: 100...1000, step: 10)
            }

            Section {
                Button("Reset to MyWhoosh defaults") { model.resetToMyWhooshDefaults() }
            } footer: {
                Text(isDirect ? "Resets every button's action and key." : "MyWhoosh keys: K = shift up, I = shift down, A / D = steer, H = show/hide UI, 1–7 = emotes.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct MappingRow: View {
    @Environment(AppModel.self) private var model
    let button: ControllerButton
    let isPressed: Bool

    private var isDirect: Bool { model.profile.outputMode == .openBikeControl }

    var body: some View {
        let mapping = model.profile.mapping(for: button)
        HStack {
            Circle()
                .fill(isPressed ? Color.green : Color.secondary.opacity(0.25))
                .frame(width: 10, height: 10)
                .animation(.easeOut(duration: 0.1), value: isPressed)
            VStack(alignment: .leading, spacing: 2) {
                Text(button.displayName)
                if isDirect {
                    if let direct = mapping.direct, !model.server.supports(direct) {
                        Text("Not supported by the connected app").font(.caption).foregroundStyle(.orange)
                    }
                } else if let combo = mapping.combo {
                    let action = MyWhooshShortcuts.action(for: combo)
                    Text(action ?? "Not a known MyWhoosh shortcut")
                        .font(.caption)
                        .foregroundStyle(action == nil ? .tertiary : .secondary)
                }
            }
            Spacer()
            if isDirect {
                Picker("", selection: Binding(
                    get: { mapping.direct },
                    set: { model.setDirect($0, for: button) }
                )) {
                    Text("None").tag(OpenBikeControl.Action?.none)
                    ForEach(OpenBikeControl.Action.allCases, id: \.self) { action in
                        Text(action.label).tag(OpenBikeControl.Action?.some(action))
                    }
                }
                .labelsHidden()
                .fixedSize()
            } else {
                KeyRecorderButton(combo: mapping.combo) { model.setCombo($0, for: button) }
            }
            Picker("", selection: Binding(
                get: { mapping.action },
                set: { model.setAction($0, for: button) }
            )) {
                ForEach(PressAction.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(isDirect ? mapping.direct == nil : mapping.combo == nil)
        }
    }
}

// MARK: - Trainer

private struct TrainerTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var trainer = model.trainer

        Form {
            Section {
                Toggle("Trainer bridge", isOn: $trainer.isEnabled)
                if trainer.isEnabled {
                    LabeledContent("Trainer", value: trainer.trainerText)
                    LabeledContent("MyWhoosh", value: trainer.appText)
                }
            } footer: {
                Text(trainer.isEnabled
                     ? "In MyWhoosh, open Device Connection and pair “\(TrainerBridge.networkName)” as the trainer " +
                       "instead of the trainer's own Bluetooth entry. It carries power, resistance control and cadence."
                     : "Off: BikeShifters leaves the trainer alone. Pair it in MyWhoosh over Bluetooth as usual " +
                       "(no cadence). On: adds cadence for trainers without a cadence sensor, such as the Van Rysel D100.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if trainer.isEnabled {
                Section("Live") {
                    LabeledContent("Cadence", value: trainer.cadence.map { "\($0) rpm" } ?? "–")
                    LabeledContent("Power", value: trainer.power.map { "\($0) W" } ?? "–")
                    LabeledContent("Speed", value: trainer.speed.map { String(format: "%.1f km/h", $0) } ?? "–")
                }
            }

            Section {
                Stepper("Chainring: \(trainer.chainringTeeth) teeth", value: $trainer.chainringTeeth, in: 20...60)
                Stepper("Rear cog: \(trainer.cogTeeth) teeth", value: $trainer.cogTeeth, in: 9...40)
            } header: {
                Text("Gearing")
            } footer: {
                Text("Cadence is worked out from the trainer's flywheel speed, so it needs the physical gear you ride in. " +
                     "The Zwift Cog has 14 teeth. Change the chainring here if you shift the front derailleur. " +
                     "Cadence reads 0 while you coast.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Log

private struct LogTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading) {
            HStack {
                Toggle("Log raw Bluetooth packets", isOn: $model.logRawPackets)
                Spacer()
                Button("Copy") {
                    let text = model.log.map { "\(Self.time.string(from: $0.date))  \($0.text)" }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button("Clear") { model.clearLog() }
            }
            ScrollViewReader { proxy in
                List(model.log) { line in
                    HStack(alignment: .firstTextBaseline) {
                        Text(Self.time.string(from: line.date)).foregroundStyle(.secondary)
                        Text(line.text).textSelection(.enabled)
                    }
                    .font(.system(.caption, design: .monospaced))
                    .id(line.id)
                }
                .onChange(of: model.log.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}
