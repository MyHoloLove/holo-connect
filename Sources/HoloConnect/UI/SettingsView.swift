import AppKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            MirroringSettings()
                .tabItem { Label("Mirroring", systemImage: "rectangle.on.rectangle") }
            ContinuitySettings()
                .tabItem { Label("Continuity", systemImage: "iphone.and.arrow.forward") }
            AdvancedSettings()
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 540)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("downloadFolder") private var downloadFolder = ""
    @AppStorage("screenshotFolder") private var screenshotFolder = ""
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.light.rawValue

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .onChange(of: appearance) { AppAppearance.current.apply() }
            }
            Section {
                LabeledContent("Save files to") {
                    FolderPicker(path: $downloadFolder, fallback: Preferences.downloadFolder)
                }
                LabeledContent("Save screenshots to") {
                    FolderPicker(path: $screenshotFolder, fallback: Preferences.screenshotFolder)
                }
            }
            Section {
                Toggle("Show holo.connect in the menu bar", isOn: $showMenuBarExtra)
            }
            UpdateSettings(updater: model.updater)
        }
        .formStyle(.grouped)
        .frame(height: 450)
    }
}

private struct UpdateSettings: View {
    @Bindable var updater: Updater

    var body: some View {
        Section("Software Update") {
            Toggle("Automatically check for updates", isOn: $updater.automaticallyChecks)
                .disabled(updater.isDevelopmentBuild)
            LabeledContent {
                Button("Check Now") { updater.checkNow() }
            } label: {
                Text("holo.connect \(updater.currentVersion)")
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var detail: String {
        if updater.isDevelopmentBuild { return "Development build: checks only when you ask." }
        guard let last = updater.lastChecked else { return "Not checked yet" }
        return "Last checked \(last.formatted(.relative(presentation: .named)))"
    }
}

private struct FolderPicker: View {
    @Binding var path: String
    let fallback: URL

    var body: some View {
        HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: currentURL.path))
                .resizable()
                .frame(width: 16, height: 16)
            Text(currentURL.lastPathComponent)
            Button("Choose…") {
                if let url = Preferences.chooseFolder(title: "Choose a Folder") { path = url.path }
            }
        }
    }

    private var currentURL: URL {
        path.isEmpty ? fallback : URL(fileURLWithPath: path)
    }
}

private struct MirroringSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var mirror = model.mirror
        Form {
            Section {
                Toggle("Show the phone inside holo.connect (like iPhone Mirroring)", isOn: $mirror.useNativeWindow)
                Picker("Quality", selection: $mirror.quality) {
                    ForEach(MirrorQuality.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Play phone audio on Mac", isOn: $mirror.forwardAudio)
                Toggle("Turn off phone screen while mirroring", isOn: $mirror.turnScreenOff)
                Toggle("Keep phone awake", isOn: $mirror.stayAwake)
            }
            Section("Window") {
                Toggle("Keep mirror window on top", isOn: $mirror.alwaysOnTop)
                if !mirror.useNativeWindow {
                    Toggle("Borderless window", isOn: $mirror.borderless)
                }
                Toggle("Show taps", isOn: $mirror.showTouches)
                Toggle("Record sessions to the Movies folder", isOn: $mirror.record)
            }
        }
        .formStyle(.grouped)
        .frame(height: 380)
    }
}

private struct ContinuitySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var continuity = model.continuity
        @Bindable var mirror = model.mirror
        @Bindable var handsFree = model.continuity.handsFree
        Form {
            Section {
                Toggle("Talk on phone calls from this Mac", isOn: $handsFree.enabled)
                Text("holo.connect connects to your phone over Bluetooth like a headset, so calls use this Mac’s microphone and speakers. Pair your phone with this Mac in Bluetooth settings first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Share clipboard with your phone", isOn: $continuity.clipboardEnabled)
                Text("Copy on one device, paste on the other. Items marked private by password managers are never shared.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show phone notifications on this Mac", isOn: $continuity.macNotificationsEnabled)
                Toggle("Show incoming calls", isOn: $continuity.callAlertsEnabled)
            }
            Section("Desktop Mode") {
                Toggle("Open apps as resizable windows (freeform)", isOn: $mirror.desktopFreeform)
                Text("Turns on Android’s “freeform windows” developer setting on your phone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
    }
}

private struct AdvancedSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("adbPathOverride") private var adbOverride = ""
    @AppStorage("scrcpyPathOverride") private var scrcpyOverride = ""

    var body: some View {
        let toolchain = model.toolchain
        Form {
            Section("Tools") {
                LabeledContent("adb") {
                    Text(toolchain.adbPath.map { "\($0) · \(toolchain.adbVersion ?? "")" } ?? "Not found")
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
                LabeledContent("scrcpy") {
                    Text(toolchain.scrcpyPath.map { "\($0) · \(toolchain.scrcpyVersion ?? "")" } ?? "Not found")
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
                TextField("Custom adb path", text: $adbOverride, prompt: Text("Automatic"))
                TextField("Custom scrcpy path", text: $scrcpyOverride, prompt: Text("Automatic"))
                Button("Apply & Rescan") { model.refreshTools() }
            }
            Section("Troubleshooting") {
                Button("Restart ADB Server") { model.devices.restartServer() }
                Button("Clear Thumbnail & Icon Cache") {
                    model.thumbnails.clearDiskCache()
                    model.appIcons.clearDiskCache()
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 400)
    }
}
