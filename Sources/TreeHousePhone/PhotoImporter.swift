import CoreTransferable
import PhotoCore
import PhotosUI
import SwiftUI

/// Copies photos into the app's own folder. iPhone apps cannot keep working on a file that
/// belongs to Photos or to another app, and the original stays untouched this way.
@MainActor
final class PhotoImporter: ObservableObject {
    @Published private(set) var isBusy = false

    /// Files from the Files app, or opened from another app.
    func add(_ urls: [URL], to model: EditorModel) {
        run(model) {
            var added: [URL] = [], failed = 0
            for url in urls {
                do { added.append(try PhotoFolder.keepShared(url)) } catch { failed += 1 }
            }
            return (added, failed)
        }
    }

    /// Photos chosen from the photo library. They may have to be fetched from iCloud first.
    func add(_ items: [PhotosPickerItem], to model: EditorModel) {
        run(model) {
            var added: [URL] = [], failed = 0
            for item in items {
                if let photo = try? await item.loadTransferable(type: PickedPhoto.self) { added.append(photo.url) } else { failed += 1 }
            }
            return (added, failed)
        }
    }

    private func run(_ model: EditorModel, _ work: @escaping @Sendable () async -> ([URL], Int)) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            let (added, failed) = await Task.detached(priority: .userInitiated, operation: work).value
            isBusy = false
            if failed > 0 {
                model.errorMessage = failed == 1 ? "One photo could not be added." : "\(failed) photos could not be added."
            }
            model.add(added)
        }
    }
}

/// The original file of a photo from the library, RAW included.
private struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { PickedPhoto(url: try PhotoFolder.keep($0.file)) }
    }
}

/// The app's copies of photos, which the Files app shows under On My iPhone › Tree House.
enum PhotoFolder {
    /// Copies a file in, or returns the copy that is already there, so its edits are found again.
    static func keep(_ file: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: photosFolder, withIntermediateDirectories: true)
        let name = file.deletingPathExtension().lastPathComponent
        let ending = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        if file.deletingLastPathComponent().resolvingSymlinksInPath().path == photosFolder.resolvingSymlinksInPath().path {
            return photosFolder.appendingPathComponent(file.lastPathComponent)
        }
        var n = 1
        while true {
            let copy = photosFolder.appendingPathComponent(name + (n == 1 ? "" : " \(n)") + ending)
            if !files.fileExists(atPath: copy.path) { try files.copyItem(at: file, to: copy); return copy }
            if files.contentsEqual(atPath: file.path, andPath: copy.path) { return copy }
            n += 1
        }
    }

    /// The same for a file lent by another app, which must be asked for and may still be in iCloud.
    static func keepShared(_ file: URL) throws -> URL {
        let lent = file.startAccessingSecurityScopedResource()
        defer { if lent { file.stopAccessingSecurityScopedResource() } }
        var problem: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: .withoutChanges, error: &problem) { ready in
            result = Result { try keep(ready) }
        }
        if let problem { throw problem }
        return try result?.get() ?? { throw CocoaError(.fileReadUnknown) }()
    }

    /// Deletes the app's copy and the edits saved beside it.
    static func delete(_ entry: LibraryEntry) {
        let photo = photosFolder.appendingPathComponent(entry.name)
        for file in [photo, EditStore().sidecar(for: photo)] { try? FileManager.default.removeItem(at: file) }
    }
}
