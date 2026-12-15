import AppKit
import SwiftUI

struct PhotosView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @AppStorage("photos.tileSize") private var tileSize: Double = 150
    @State private var selection = Set<String>()

    private var library: PhotoLibrary { model.photos }

    var body: some View {
        VStack(spacing: 10) {
            PageHeader(title: "Photos", subtitle: subtitle) {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.3x3").font(.system(size: 12, weight: .medium)).foregroundStyle(Style.secondary)
                    Slider(value: $tileSize, in: 90...280).frame(width: 104).controlSize(.mini)
                    Image(systemName: "square").font(.system(size: 12, weight: .medium)).foregroundStyle(Style.secondary)
                }
                .padding(.horizontal, 15)
                .frame(height: 40)
                .background(Style.pill, in: Capsule())
                .help("Size")
                CircleButton(symbol: "arrow.clockwise", help: "Refresh") { reload() }
                Button { save() } label: {
                    Label(selection.isEmpty ? "Save to Mac" : "Save \(selection.count) to Mac", systemImage: "arrow.down")
                }
                .prominentStyle()
                .disabled(selection.isEmpty)
                .help("Save the selected photos to \(Preferences.downloadFolder.lastPathComponent)")
            }
            .padding(.bottom, PageHeaderMetrics.gap - 18) // the month's own margin makes up the rest
        Group {
            if library.isLoading && library.photos.isEmpty {
                SkeletonGrid(minimum: tileSize, fill: Style.pill)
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
        .screenMargins()
        .padding(.bottom, -24)
        .navigationTitle("Photos")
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize * 1.5), spacing: 8)],
                      spacing: 8, pinnedViews: [.sectionHeaders]) {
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
                        HStack(spacing: 8) {
                            Text(section.title).font(.system(size: 13, weight: .medium))
                            Text("\(section.photos.count)").font(.system(size: 12)).monospacedDigit().opacity(0.55)
                        }
                        .padding(.horizontal, 15)
                        .frame(height: 34)
                        .glassBackground(in: Capsule())
                        .padding(.vertical, 8)
                        .padding(.leading, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20, style: .continuous))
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
    @State private var hovering = false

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
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                if isSelected {
                    shape.fill(Color.white.opacity(0.25)).overlay { shape.strokeBorder(Style.lime, lineWidth: 4) }
                } else {
                    shape.strokeBorder(Style.black.opacity(hovering ? 0.35 : 0), lineWidth: 1.5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Style.onLime, Style.lime)
                        .font(.title2)
                        .padding(6)
                        .shadow(radius: 2)
                }
            }
            .scaleEffect(isSelected ? 0.95 : (hovering ? 1.02 : 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: hovering)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isSelected)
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
