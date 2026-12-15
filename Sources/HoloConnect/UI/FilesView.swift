import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @AppStorage("files.viewMode") private var viewMode = "list"
    @State private var selection = Set<RemoteFile.ID>()
    @State private var sortOrder = [KeyPathComparator(\RemoteFile.name, comparator: .localizedStandard)]
    @State private var search = ""
    @State private var isDropTargeted = false

    @State private var renaming: RemoteFile?
    @State private var renameText = ""
    @State private var isCreatingFolder = false
    @State private var newFolderName = "untitled folder"
    @State private var pendingDelete: [RemoteFile] = []
    @State private var isConfirmingDelete = false

    private var browser: FileBrowser { model.files }

    private var items: [RemoteFile] {
        var list = browser.visibleItems
        if Preferences.hidesPersonal { list = list.filter { $0.isDirectory && !$0.name.contains(".") } }
        if !search.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(search) }
        }
        let sorted = list.sorted(using: sortOrder)
        return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
    }

    private var selectedFiles: [RemoteFile] {
        items.filter { selection.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 14) {
            header.padding(.bottom, PageHeaderMetrics.gap - 14)
            places
            VStack(spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                pathBar
            }
            .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
            .card()
        }
            .screenMargins()
            .navigationTitle(browser.title)
            .dropDestination(for: URL.self) { urls, _ in
                model.upload(urls, to: browser.path)
                return true
            } isTargeted: { isDropTargeted = $0 }
            .overlay { if isDropTargeted { DropCurtain(symbol: "arrow.down.doc.fill", title: "Copy to \(browser.title)") } }
            .animation(.move, value: isDropTargeted)
            .task(id: device.serial) {
                if let adb = model.adb { browser.attach(device, adb: adb) }
            }
            .onChange(of: browser.path) { selection.removeAll() }
            .onDeleteCommand { confirmDelete(selectedFiles) }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Rename") {
                    if let renaming { model.rename(renaming, to: renameText) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .alert("New Folder", isPresented: $isCreatingFolder) {
                TextField("Name", text: $newFolderName)
                Button("Create") { model.newFolder(named: newFolderName, in: browser.path) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(deleteTitle, isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) { model.delete(pendingDelete) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can’t be undone. The items will be permanently removed from your phone.")
            }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let error = browser.error, browser.items.isEmpty {
            ContentUnavailableView {
                Label("Can’t Open This Folder", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                HStack {
                    if browser.canGoBack { Button("Go Back") { browser.goBack() } }
                    Button("Try Again") { browser.reload() }
                }
            }
        } else if browser.isLoading && browser.items.isEmpty {
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            ContentUnavailableView(
                search.isEmpty ? "Empty Folder" : "No Results",
                systemImage: search.isEmpty ? "folder" : "magnifyingglass",
                description: Text(search.isEmpty ? "Drag files here from Finder to copy them to your phone." : "Nothing in this folder matches “\(search)”.")
            )
        } else if viewMode == "grid" {
            gridView
        } else {
            tableView
        }
    }

    private var tableView: some View {
        Table(of: RemoteFile.self, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { file in
                HStack(spacing: 8) {
                    FileIconView(file: file).frame(width: 18, height: 18)
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                }
            }
            .width(min: 200, ideal: 340)

            TableColumn("Date Modified", value: \.sortDate) { file in
                Text(Format.shortDate(file.modified)).foregroundStyle(.secondary)
            }
            .width(min: 130, ideal: 180)

            TableColumn("Size", value: \.size) { file in
                Text(file.isDirectory ? "--" : Format.bytes(file.size))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 64, ideal: 84)

            TableColumn("Kind", value: \.kind) { file in
                Text(file.kind).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 80, ideal: 130)
        } rows: {
            ForEach(items) { file in
                TableRow(file)
                    .draggable(RemoteFileDrag(file, serial: device.serial))
            }
        }
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: RemoteFile.ID.self) { ids in
            menu(for: items.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            open(items.filter { ids.contains($0.id) })
        }
        .onKeyPress(.space) {
            guard let file = selectedFiles.first, !file.isDirectory else { return .ignored }
            model.quickLook(file)
            return .handled
        }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108, maximum: 128), spacing: 8)], spacing: 16) {
                ForEach(items) { file in
                    FileTile(file: file, device: device, isSelected: selection.contains(file.id))
                        .onTapGesture(count: 2) { open([file]) }
                        .onTapGesture { select(file) }
                        .contextMenu {
                            menu(for: selection.contains(file.id) ? selectedFiles : [file])
                        }
                        .draggable(RemoteFileDrag(file, serial: device.serial)) {
                            FileIconView(file: file).frame(width: 64, height: 64)
                        }
                }
            }
            .padding(20)
        }
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { selection.removeAll() }
        }
    }

    // MARK: Path bar

    private var pathBar: some View {
        HStack(spacing: 4) {
            ForEach(Array(browser.breadcrumbs.enumerated()), id: \.offset) { index, crumb in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                Button {
                    browser.open(crumb.path)
                } label: {
                    HStack(spacing: 4) {
                        if index == 0 {
                            Image(systemName: "internaldrive").foregroundStyle(.secondary)
                        } else {
                            Image(nsImage: FileIcons.folder).resizable().frame(width: 14, height: 14)
                        }
                        Text(crumb.title).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 12)
            if browser.isLoading {
                ProgressView().controlSize(.mini)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 22)
        .frame(height: 40)
        .overlay(alignment: .top) { Rectangle().fill(Style.hairline).frame(height: 1) }
    }

    private var footerText: String {
        var text = items.count == 1 ? "1 item" : "\(items.count) items"
        if !selection.isEmpty { text = "\(selection.count) of " + text + " selected" }
        if let storage = device.info.storage {
            text += ", \(Format.bytes(storage.available)) available"
        }
        return text
    }

    // MARK: Header

    private var header: some View {
        PageHeader(title: currentPlace.map { $0.path == browser.path ? $0.title : browser.title } ?? browser.title, subtitle: footerText) {
            SearchField(text: $search, prompt: "Search").frame(width: 190)
            PillPicker(selection: $viewMode, options: [("grid", "Icons", "square.grid.2x2"), ("list", "List", "list.bullet")])
            Menu {
                Button("New Folder") { newFolderName = "untitled folder"; isCreatingFolder = true }
                Button("Save Selection To…") {
                    if let folder = Preferences.chooseFolder(title: "Save to") { model.download(selectedFiles, to: folder) }
                }
                .disabled(selection.isEmpty)
                Divider()
                Toggle("Show Hidden Files", isOn: Binding(get: { browser.showHidden }, set: { browser.showHidden = $0 }))
                Button("Refresh") { browser.reload() }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)).frame(width: 40, height: 40)
                    .background(Style.pill, in: Circle())
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            if selection.isEmpty {
                Button { chooseUpload() } label: { Label("Copy to Phone", systemImage: "arrow.up") }
                    .prominentStyle()
                    .help("Copy files from your Mac to this folder")
            } else {
                Button { model.download(selectedFiles) } label: { Label("Save \(selection.count) to Mac", systemImage: "arrow.down") }
                    .prominentStyle()
                    .help("Save the selected items to \(Preferences.downloadFolder.lastPathComponent)")
            }
        }
    }

    /// Back and forward, and the phone's usual folders.
    private var places: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                CircleButton(symbol: "chevron.left", help: "Back") { browser.goBack() }
                    .disabled(!browser.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                CircleButton(symbol: "chevron.right", help: "Forward") { browser.goForward() }
                    .disabled(!browser.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(StorageLocation.allCases) { location in
                        PlaceChip(title: location.title, symbol: location.symbol, selected: location == currentPlace) {
                            withAnimation(.move) { model.select(.location(location)) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    /// The most specific usual folder that contains the open one.
    private var currentPlace: StorageLocation? {
        StorageLocation.allCases
            .filter { browser.path == $0.path || browser.path.hasPrefix($0.path + "/") }
            .max { $0.path.count < $1.path.count }
    }

    // MARK: Actions

    @ViewBuilder
    private func menu(for files: [RemoteFile]) -> some View {
        if files.isEmpty {
            Button("New Folder") { newFolderName = "untitled folder"; isCreatingFolder = true }
            Button("Copy Files to Phone…") { chooseUpload() }
        } else {
            Button("Open") { open(files) }
            if files.count == 1, !files[0].isDirectory {
                Button("Quick Look") { model.quickLook(files[0]) }
            }
            Divider()
            Button("Save to \(Preferences.downloadFolder.lastPathComponent)") { model.download(files) }
            Button("Save To…") {
                if let folder = Preferences.chooseFolder(title: "Save to") { model.download(files, to: folder) }
            }
            Divider()
            if files.count == 1 {
                Button("Rename…") {
                    renameText = files[0].name
                    renaming = files[0]
                }
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(files.map(\.path).joined(separator: "\n"), forType: .string)
            }
            Divider()
            Button("Delete…", role: .destructive) { confirmDelete(files) }
        }
    }

    private func open(_ files: [RemoteFile]) {
        guard let first = files.first else { return }
        if first.isDirectory {
            browser.open(first.path)
        } else {
            model.quickLook(first)
        }
    }

    private func select(_ file: RemoteFile) {
        if NSEvent.modifierFlags.contains(.command) {
            if selection.contains(file.id) { selection.remove(file.id) } else { selection.insert(file.id) }
        } else {
            selection = [file.id]
        }
    }

    private func chooseUpload() {
        let panel = NSOpenPanel()
        panel.title = "Copy to \(browser.title)"
        panel.prompt = "Copy to Phone"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            model.upload(panel.urls, to: browser.path)
        }
    }

    private func confirmDelete(_ files: [RemoteFile]) {
        guard !files.isEmpty else { return }
        pendingDelete = files
        isConfirmingDelete = true
    }

    private var deleteTitle: String {
        pendingDelete.count == 1 ? "Delete “\(pendingDelete[0].name)”?" : "Delete \(pendingDelete.count) items?"
    }
}

struct FileTile: View {
    @Environment(AppModel.self) private var model
    let file: RemoteFile
    let device: Device
    let isSelected: Bool

    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 66, height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                } else {
                    FileIconView(file: file).frame(width: 66, height: 66)
                }
            }
            .frame(width: 80, height: 80)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Style.soft : Color.clear)
            )
            Text(file.name)
                .font(.system(size: 12))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .foregroundStyle(isSelected ? Style.onBlack : Style.black)
                .background { if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Style.black) } }
        }
        .frame(width: 112)
        .contentShape(Rectangle())
        .task(id: file.id) {
            guard file.category == .image, file.size < 40_000_000 else { return }
            if let cached = model.thumbnails.cached(deviceID: device.id, path: file.path, size: file.size) {
                thumbnail = cached
                return
            }
            let image = await model.thumbnails.thumbnail(deviceID: device.id, serial: device.serial, path: file.path, size: file.size)
            withAnimation(.easeIn(duration: 0.2)) { thumbnail = image }
        }
    }
}
