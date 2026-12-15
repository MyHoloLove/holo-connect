import Foundation
import Observation

/// Finder-style navigation state for the phone's storage.
@MainActor @Observable
final class FileBrowser {
    static let root = "/sdcard"

    private(set) var path = FileBrowser.root
    private(set) var items: [RemoteFile] = []
    private(set) var isLoading = false
    private(set) var backStack: [String] = []
    private(set) var forwardStack: [String] = []
    var error: String?

    var showHidden = UserDefaults.standard.bool(forKey: "files.showHidden") {
        didSet { UserDefaults.standard.set(showHidden, forKey: "files.showHidden") }
    }

    private var deviceID: String?
    private(set) var serial: String?
    private var adb: ADB?
    private var token = UUID()

    var visibleItems: [RemoteFile] { showHidden ? items : items.filter { !$0.isHidden } }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { path != Self.root && path != "/" }

    var title: String {
        path == Self.root ? "Internal Storage" : (path as NSString).lastPathComponent
    }

    var breadcrumbs: [(title: String, path: String)] {
        guard path.hasPrefix(Self.root) else {
            var crumbs: [(String, String)] = [("/", "/")]
            var current = ""
            for part in path.split(separator: "/") {
                current += "/" + part
                crumbs.append((String(part), current))
            }
            return crumbs
        }
        var crumbs: [(String, String)] = [("Internal Storage", Self.root)]
        var current = Self.root
        for part in path.dropFirst(Self.root.count).split(separator: "/") {
            current += "/" + part
            crumbs.append((String(part), current))
        }
        return crumbs
    }

    func attach(_ device: Device, adb: ADB) {
        self.adb = adb
        if deviceID == nil {
            // First phone: keep whatever location was picked before it attached.
            deviceID = device.id
            serial = device.serial
            reload()
        } else if deviceID != device.id {
            deviceID = device.id
            serial = device.serial
            backStack = []
            forwardStack = []
            items = []
            path = Self.root
            reload()
        } else if serial != device.serial {
            serial = device.serial
        }
    }

    func open(_ newPath: String) {
        guard serial != nil else { path = newPath; return }
        guard newPath != path else { reload(); return }
        backStack.append(path)
        forwardStack.removeAll()
        path = newPath
        reload()
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(path)
        path = previous
        reload()
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(path)
        path = next
        reload()
    }

    func goUp() {
        guard canGoUp else { return }
        open((path as NSString).deletingLastPathComponent)
    }

    func reload() {
        guard let serial, let adb else { return }
        if Demo.isOn {
            items = Demo.files(in: path).sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            error = nil
            return
        }
        let current = path
        let token = UUID()
        self.token = token
        isLoading = true
        error = nil
        Task {
            do {
                let list = try await adb.list(serial, path: current)
                guard token == self.token else { return }
                items = list.sorted { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            } catch {
                guard token == self.token else { return }
                items = []
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }
}

struct PhotoSection: Identifiable {
    let id: String
    let title: String
    let photos: [RemotePhoto]
}

@MainActor @Observable
final class PhotoLibrary {
    private(set) var photos: [RemotePhoto] = []
    private(set) var sections: [PhotoSection] = []
    private(set) var isLoading = false
    var error: String?
    private var loadedDeviceID: String?

    func load(_ device: Device, adb: ADB, force: Bool = false) {
        guard force || loadedDeviceID != device.id, !isLoading else { return }
        loadedDeviceID = device.id
        if Demo.isOn {
            photos = Demo.photos
            sections = Self.group(photos)
            return
        }
        isLoading = true
        error = nil
        Task {
            do {
                let result = try await adb.recentPhotos(device.serial)
                photos = result
                sections = Self.group(result)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    private static func group(_ photos: [RemotePhoto]) -> [PhotoSection] {
        let calendar = Calendar.current
        var sections: [PhotoSection] = []
        var currentKey = ""
        var bucket: [RemotePhoto] = []
        var currentTitle = ""
        for photo in photos {
            let comps = calendar.dateComponents([.year, .month], from: photo.date)
            let key = "\(comps.year ?? 0)-\(comps.month ?? 0)"
            if key != currentKey {
                if !bucket.isEmpty { sections.append(PhotoSection(id: currentKey, title: currentTitle, photos: bucket)) }
                currentKey = key
                bucket = []
                currentTitle = photo.date == .distantPast ? "Undated" : photo.date.formatted(.dateTime.month(.wide).year())
            }
            bucket.append(photo)
        }
        if !bucket.isEmpty { sections.append(PhotoSection(id: currentKey, title: currentTitle, photos: bucket)) }
        return sections
    }
}

@MainActor @Observable
final class AppLibrary {
    private(set) var apps: [AndroidApp] = []
    /// Each package's APK files on the phone (base first), used to extract icons.
    private(set) var apkPaths: [String: [String]] = [:]
    private(set) var isLoading = false
    var error: String?
    private var loadedDeviceID: String?

    func load(_ device: Device, adb: ADB, force: Bool = false) {
        guard force || loadedDeviceID != device.id, !isLoading else { return }
        loadedDeviceID = device.id
        if Demo.isOn {
            apps = Demo.apps
            return
        }
        isLoading = true
        error = nil
        let serial = device.serial
        Task {
            do {
                async let pathsTask = adb.apkPaths(serial)
                async let labelsTask: [String: String] = {
                    guard let scrcpy = ToolPaths.scrcpy else { return [:] }
                    return await Scrcpy.appLabels(scrcpy: scrcpy, serial: serial)
                }()
                let found = try await adb.launchableApps(serial)
                // Reading every app's name takes the phone several seconds, so show the apps with
                // the names from last time first.
                var labels = Self.savedLabels()
                apkPaths = await pathsTask
                apps = Self.named(found, labels)
                let fresh = await labelsTask
                if !fresh.isEmpty {
                    labels.merge(fresh) { $1 }
                    Self.save(labels)
                    apps = Self.named(found, labels)
                }
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    private static func named(_ found: [AndroidApp], _ labels: [String: String]) -> [AndroidApp] {
        found.map { AndroidApp(package: $0.package, isSystem: $0.isSystem, label: labels[$0.package]) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static let labelsURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        .appendingPathComponent("holo.connect/app-names.json")

    private static func savedLabels() -> [String: String] {
        guard let data = try? Data(contentsOf: labelsURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private static func save(_ labels: [String: String]) {
        try? FileManager.default.createDirectory(at: labelsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(labels).write(to: labelsURL)
    }

    func remove(_ package: String) {
        apps.removeAll { $0.package == package }
    }
}
