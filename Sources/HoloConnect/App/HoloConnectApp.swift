import AppKit
import SwiftUI

@main
struct HoloConnectApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    var body: some Scene {
        Window("holo.connect", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1080, minHeight: 690)
                .ignoresSafeArea()
        }
        .defaultSize(width: 1300, height: 820)
        // Each screen draws its own title, on the canvas.
        .windowStyle(.hiddenTitleBar)
        .commands { HoloConnectCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarPanel()
                .environment(model)
        } label: {
            Image(nsImage: LogoMark.menuBarImage)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Also makes `swift run` behave like a real app (Dock icon, focus).
        // Diagnostics: `-inBackground YES` stays out of the Dock and behind other windows.
        let inBackground = UserDefaults.standard.bool(forKey: "inBackground")
        NSApp.setActivationPolicy(inBackground ? .accessory : .regular)
        if inBackground {
            DispatchQueue.main.async { NSApp.windows.forEach { $0.orderBack(nil) } }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        AppAppearance.current.apply()
        // Tells a development build apart from an installed copy in the Dock.
        if Updater.isDevelopmentBuild { NSApp.dockTile.badgeLabel = "DEV" }
        // Diagnostics: `-forceAppearance light|dark` (screenshots in either mode).
        switch UserDefaults.standard.string(forKey: "forceAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        if UserDefaults.standard.bool(forKey: "callAudioSelfTest") { CallAudioEngine.runSelfTest() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Files dropped on holo.connect's Dock icon (or "Open With → holo.connect") go to the phone.
    func application(_ application: NSApplication, open urls: [URL]) {
        NotificationCenter.default.post(name: .holoSendFiles, object: urls)
    }
}

extension Notification.Name {
    static let holoSendFiles = Notification.Name("HoloConnectSendFiles")
}

struct HoloConnectCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { model.updater.checkNow() }
        }

        CommandMenu("Phone") {
            Button("Mirror Screen") {
                if let device = model.device { model.mirror.start(.screen, on: device) }
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(model.device == nil)

            Button("Take Screenshot") { model.takeScreenshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.device == nil)

            Button("Lock or Wake") { model.sendKey(26) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(model.device == nil)

            Button("Send Files to Phone…") { model.sendFilesToPhone() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(model.device == nil)

            Divider()

            Button("Refresh") {
                model.devices.refreshDetails()
                model.files.reload()
            }
            .keyboardShortcut("r")
        }

        CommandGroup(after: .sidebar) {
            Button("Overview") { model.select(.overview) }.keyboardShortcut("1")
            Button("Mirroring") { model.select(.mirroring) }.keyboardShortcut("2")
            Button("Apps") { model.select(.apps) }.keyboardShortcut("3")
            Button("Photos") { model.select(.photos) }.keyboardShortcut("4")
            Button("Files") { model.select(.location(.internalStorage)) }.keyboardShortcut("5")
            Button("Wireless") { model.select(.wireless) }.keyboardShortcut("6")
            Button("Messages") { model.select(.messages) }.keyboardShortcut("7")
            Button("Calls") { model.select(.calls) }.keyboardShortcut("8")
            Button("Notifications") { model.select(.notifications) }.keyboardShortcut("9")
            Divider()
        }
    }
}
