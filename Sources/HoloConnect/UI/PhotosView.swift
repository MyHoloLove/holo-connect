import AppKit
import SwiftUI

struct PhotosView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @AppStorage("photos.tileSize") private var tileSize: Double = 150
    @State private var selection = Set<String>()

    private var library: PhotoLibrary { model.photos }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(symbol: "photo.on.rectangle.angled", tint: .pink, title: "Photos", subtitle: subtitle) {
                HStack(spacing: 6) {
                    Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                    Slider(value: $tileSize, in: 90...280)
                        .frame(width: 110)
                        .controlSize(.small)
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                }
                .help("Zoom")
                .padding(.trailing, 4)
                if selection.isEmpty {
                    Button { save() } label: {
                        Label("Save to Mac", systemImage: "square.and.arrow.down")
                    }
                    .glassStyle()
                    .disabled(true)
                } else {
                    Button { save() } label: {
                        Label("Save \(selection.count) to Mac", systemImage: "square.and.arrow.down")
                    }
                    .prominentStyle()
                    .help("Save the selected photos to \(Preferences.downloadFolder.lastPathComponent)")
                }
                Button { reload() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .glassStyle()
                .help("Refresh")
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 12)
        Group {
            if library.isLoading && library.photos.isEmpty {
                ProgressView("Loading Photos…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = library.error, library.photos.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t Load Photos", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { reload() }
                }
            } else if library.photos.isEmpty {
                ContentUnavailableView("No Photos", systemImage: "photo.on.rectangle.angled",
                                       description: Text("Photos and screenshots from your phone will appear here."))
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Photos")
        .navigationSubtitle(subtitle)
        .hidesToolbarTitle()
        .task(id: device.id) {
            if let adb = model.adb { library.load(device, adb: adb) }
        }
        .onDeleteCommand {}
    }

    private var subtitle: String {
        if !selection.isEmpty { return "\(selection.count) selected" }
        let count = library.photos.count
        return count == 0 ? device.name : "\(count.formatted()) photos"
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize * 1.5), spacing: 3)],
                      spacing: 3, pinnedViews: [.sectionHeaders]) {
                ForEach(library.sections) { section in
                    Section {
                        ForEach(section.photos) { photo in
                            PhotoTile(photo: photo, device: device, isSelected: selection.contains(photo.id))
                                .onTapGesture(count: 2) { model.quickLook(photo.asFile) }
                                .onTapGesture { select(photo) }
                                .draggable(RemoteFileDrag(photo.asFile, serial: device.serial))
                                .contextMenu { menu(for: photo) }
                        }
                    } header: {
                        HStack {
                            Text(section.title).font(.title3.weight(.bold))
                            Spacer()
                            Text("\(section.photos.count)").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(.bar)
                    }
                }
            }
        }
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { selection.removeAll() }
        }
    }

    @ViewBuilder
    private func menu(for photo: RemotePhoto) -> some View {
        let targets = selection.contains(photo.id) ? library.photos.filter { selection.contains($0.id) } : [photo]
        Button("Open") { model.quickLook(photo.asFile) }
        Button(targets.count == 1 ? "Save to \(Preferences.downloadFolder.lastPathComponent)" : "Save \(targets.count) Photos to \(Preferences.downloadFolder.lastPathComponent)") {
            model.download(targets.map(\.asFile))
        }
        Divider()
        Button("Show in Files") {
            model.showInFiles((photo.path as NSString).deletingLastPathComponent)
        }
    }

    private func select(_ photo: RemotePhoto) {
        if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
            if selection.contains(photo.id) { selection.remove(photo.id) } else { selection.insert(photo.id) }
        } else {
            selection = selection == [photo.id] ? [] : [photo.id]
        }
    }

    private func save() {
        model.download(library.photos.filter { selection.contains($0.id) }.map(\.asFile))
        selection.removeAll()
    }

    private func reload() {
        if let adb = model.adb { library.load(device, adb: adb, force: true) }
    }
}

struct PhotoTile: View {
    @Environment(AppModel.self) private var model
    let photo: RemotePhoto
    let device: Device
    let isSelected: Bool

    @State private var image: NSImage?

    var body: some View {
        Color.primary.opacity(0.06)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if Demo.isOn {
                    LinearGradient(colors: Palette.colors(for: photo.path), startPoint: .topLeading, endPoint: .bottomTrailing)
                        .opacity(0.75)
                }
            }
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .overlay {
                if isSelected {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .background(Color.accentColor.opacity(0.12))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .font(.title2)
                        .padding(6)
                        .shadow(radius: 2)
                }
            }
            .contentShape(Rectangle())
            .task(id: photo.id) {
                if let cached = model.thumbnails.cached(deviceID: device.id, path: photo.path, size: photo.size) {
                    image = cached
                    return
                }
                let loaded = await model.thumbnails.thumbnail(deviceID: device.id, serial: device.serial, path: photo.path, size: photo.size)
                withAnimation(.easeIn(duration: 0.2)) { image = loaded }
            }
    }
}
