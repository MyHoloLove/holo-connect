import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Lets files on the phone be dragged straight into Finder (or any app).
/// The file is only copied off the phone when it's actually dropped.
struct RemoteFileDrag: Transferable {
    let serial: String
    let path: String
    let name: String
    let isDirectory: Bool

    init(_ file: RemoteFile, serial: String) {
        self.serial = serial
        self.path = file.path
        self.name = file.name
        self.isDirectory = file.isDirectory
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .folder) { item in
            SentTransferredFile(try await item.pull())
        }
        .exportingCondition { $0.isDirectory }
        .suggestedFileName { $0.name }

        FileRepresentation(exportedContentType: .data) { item in
            SentTransferredFile(try await item.pull())
        }
        .exportingCondition { !$0.isDirectory }
        .suggestedFileName { $0.name }
    }

    func pull() async throws -> URL {
        guard let adb = ToolPaths.adb else { throw ShellError.notFound("adb") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holo-drag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(name)
        let result = try await Shell.run(adb, ["-s", serial, "pull", "-a", path, destination.path], timeout: nil)
        guard result.ok else { throw ShellError.failed(result.message) }
        return destination
    }
}
