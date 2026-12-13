import Foundation

/// A photo the user has worked on, so they can return to it later.
public struct LibraryEntry: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var path: String
    /// Finds the file again after it is moved or renamed.
    public var bookmark: Data?
    public var lastOpened: Date
    /// A second copy of the edits, in case the file beside the photo goes missing.
    public var settings: EditSettings?

    public init(url: URL, date: Date = Date()) {
        path = url.standardizedFileURL.path
        bookmark = try? url.bookmarkData()
        lastOpened = date
    }

    public var name: String { (path as NSString).lastPathComponent }

    /// Where the photo is now, or nil if it cannot be found.
    public func locate() -> URL? {
        if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        var stale = false
        guard let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}

/// The list of photos in progress, newest first, with a small picture of each.
public struct LibraryStore {
    let folder: URL
    var file: URL { folder.appendingPathComponent("Photos.json") }
    public init(folder: URL = appSupportFolder) { self.folder = folder }

    public func load() -> [LibraryEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        if let entries = try? JSONDecoder().decode([LibraryEntry].self, from: data) { return entries }
        // Never overwrite a list that could not be read; set it aside instead.
        try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("Photos-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        return []
    }

    public func save(_ entries: [LibraryEntry]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }

    public func thumbnail(_ id: UUID) -> URL {
        folder.appendingPathComponent("Thumbnails").appendingPathComponent("\(id.uuidString).jpg")
    }
}
