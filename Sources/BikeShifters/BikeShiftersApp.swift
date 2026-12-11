import AppKit
import SwiftUI

@main
struct BikeShiftersApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // A plain `let` instead of @State: the SwiftUI macro plugin isn't shipped with the Command Line
    // Tools, and the App struct lives for the whole process anyway.
    private let model = AppModel()

    var body: some Scene {
        Window("BikeShifters", id: "main") {
            ContentView()
                .environment(model)
                .onAppear { appDelegate.model = model }
        }
        .defaultSize(width: 640, height: 720)

        MenuBarExtra {
            MenuBarContent()
                .environment(model)
        } label: {
            Image(systemName: model.controller.isConnected ? "bicycle.circle.fill" : "bicycle.circle")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    // Keep running in the menu bar when the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.shutdown() }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        @Bindable var trainer = model.trainer
        Text(model.controller.statusText)
        if let battery = model.controller.batteryLevel {
            Text("Battery \(battery)%")
        }
        if model.profile.outputMode == .openBikeControl {
            Text("MyWhoosh: \(model.appConnectionText)")
        }
        Divider()
        Toggle("Send button presses", isOn: $model.isEnabled)
        Toggle("Trainer bridge (cadence)", isOn: $trainer.isEnabled)
        if trainer.isEnabled {
            Text("Trainer: \(trainer.trainerText)")
            if let cadence = trainer.cadence { Text("Cadence \(cadence) rpm") }
        }
        if model.controller.isConnected {
            Button("Disconnect") { model.controller.disconnect() }
        } else {
            Button("Scan for controller") { model.controller.startScanning() }
        }
        Divider()
        Button("Open BikeShifters…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quit") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
