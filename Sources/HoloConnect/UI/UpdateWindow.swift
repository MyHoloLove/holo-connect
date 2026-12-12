import AppKit
import SwiftUI

/// The software update window: offers a new version, then shows it downloading and installing.
@MainActor
final class UpdateWindowController {
    private var window: NSWindow?

    func show(_ updater: Updater) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: UpdateView(updater: updater))
        // The window follows the content as it changes (offer, progress, result).
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.title = "Software Update"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.setContentSize(host.view.fittingSize)
        window.center()
        let observer = WindowCloseObserver { [weak updater, weak self] in
            self?.window = nil
            updater?.dismiss()
        }
        observer.watch(window)
        objc_setAssociatedObject(window, &WindowCloseObserver.key, observer, .OBJC_ASSOCIATION_RETAIN)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        let window = self.window
        self.window = nil
        window?.close()
    }
}

/// Calls back once when the window closes (its close button or `close()`).
private final class WindowCloseObserver: NSObject {
    nonisolated(unsafe) static var key = 0
    private let onClose: () -> Void
    private var token: NSObjectProtocol?

    init(onClose: @escaping () -> Void) { self.onClose = onClose }

    func watch(_ window: NSWindow) {
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            guard let self, let token = self.token else { return }
            NotificationCenter.default.removeObserver(token)
            self.token = nil
            self.onClose()
        }
    }
}

struct UpdateView: View {
    let updater: Updater

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .frame(width: 400, alignment: .leading)
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 20)
        .animation(.smooth(duration: 0.25), value: updater.phase)
    }

    @ViewBuilder
    private var content: some View {
        switch updater.phase {
        case .idle, .checking:
            Text("Checking for Updates…").font(.title3.weight(.semibold))
            ProgressView().progressViewStyle(.linear)
            buttons { Button("Cancel") { updater.dismiss() }.keyboardShortcut(.cancelAction) }

        case .upToDate:
            Text("You’re up to date!").font(.title3.weight(.semibold))
            Text("holo.connect \(updater.currentVersion) is the newest version available.")
                .foregroundStyle(.secondary)
            buttons { Button("OK") { updater.dismiss() }.keyboardShortcut(.defaultAction) }

        case .available(let release):
            Text("A new version of holo.connect is available!").font(.title3.weight(.semibold))
            Text("holo.connect \(release.version) is now available — you have \(updater.currentVersion). Would you like to install it now?")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ReleaseNotesView(notes: release.notes)
            HStack {
                Button("Skip This Version") { updater.skip(release) }
                Spacer()
                Button("Remind Me Later") { updater.remindLater() }.keyboardShortcut(.cancelAction)
                Button("Install Update") { updater.install(release) }
                    .keyboardShortcut(.defaultAction)
                    .prominentStyle()
            }
            .padding(.top, 4)

        case .downloading(let received, let total):
            Text("Downloading holo.connect \(updater.offered?.version ?? "")…").font(.title3.weight(.semibold))
            ProgressView(value: total > 0 ? min(Double(received) / Double(total), 1) : nil)
                .progressViewStyle(.linear)
            Text(total > 0 ? "\(Self.megabytes(received)) of \(Self.megabytes(total))" : Self.megabytes(received))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            buttons { Button("Cancel") { updater.dismiss() }.keyboardShortcut(.cancelAction) }

        case .installing:
            Text("Installing holo.connect \(updater.offered?.version ?? "")…").font(.title3.weight(.semibold))
            ProgressView().progressViewStyle(.linear)
            Text("Checking the download and putting it in place.").font(.callout).foregroundStyle(.secondary)

        case .relaunching:
            Text("Restarting holo.connect…").font(.title3.weight(.semibold))
            ProgressView().progressViewStyle(.linear)
            Text("The new version will open in a moment.").font(.callout).foregroundStyle(.secondary)

        case .failed(let message):
            Text("The update didn’t finish").font(.title3.weight(.semibold))
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            buttons {
                Button("Download Manually") {
                    updater.openReleasePage()
                    updater.dismiss()
                }
                Button("OK") { updater.dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func buttons<B: View>(@ViewBuilder _ content: () -> B) -> some View {
        HStack {
            Spacer()
            content()
        }
        .padding(.top, 4)
    }

    private static func megabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// The release's notes, without the install steps (the updater does those).
private struct ReleaseNotesView: View {
    let notes: String

    var body: some View {
        let lines = Self.lines(notes)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Release Notes").font(.callout.weight(.semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            switch line {
                            case .heading(let text):
                                Text(text).font(.callout.weight(.semibold)).padding(.top, 4)
                            case .bullet(let text):
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("•").foregroundStyle(.secondary)
                                    Text(Self.inline(text))
                                }
                                .font(.callout)
                            case .text(let text):
                                Text(Self.inline(text)).font(.callout)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .textSelection(.enabled)
                }
                .frame(height: 140)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
            }
        }
    }

    enum Line { case heading(String), bullet(String), text(String) }

    static func lines(_ markdown: String) -> [Line] {
        var result: [Line] = []
        var skipping = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let title = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                skipping = title.lowercased() == "install"
                if !skipping, !title.isEmpty { result.append(.heading(title)) }
                continue
            }
            guard !skipping, !line.isEmpty else { continue }
            if line.hasPrefix("* ") || line.hasPrefix("- ") {
                result.append(.bullet(String(line.dropFirst(2))))
            } else {
                result.append(.text(line))
            }
        }
        return result
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
