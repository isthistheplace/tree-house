import CryptoKit
import Foundation

private func encoder() -> JSONEncoder {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    return e
}

/// Set by the app's own checks to keep test data away from the real library.
private let testFolder = ProcessInfo.processInfo.environment["TREEHOUSE_DATA"].map { URL(fileURLWithPath: $0) }
public let appSupportFolder: URL = testFolder ?? FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tree House")

#if os(iOS)
/// The iPhone app keeps its own copy of each photo here. The Files app shows this folder.
public let photosFolder: URL = testFolder?.appendingPathComponent("Photos")
    ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Photos")
#endif

/// Saves each photo's edits in a small file beside it ("P1000123.RW2.treehouse.json").
/// If that folder is read-only, such as a locked card, edits go to the app's own folder.
public struct EditStore {
    let fallback: URL
    public init(fallback: URL = appSupportFolder.appendingPathComponent("Edits")) { self.fallback = fallback }

    public func sidecar(for photo: URL) -> URL { photo.appendingPathExtension("treehouse.json") }
    /// Name used by the first version of the app.
    func oldSidecar(for photo: URL) -> URL { photo.appendingPathExtension("safelight.json") }

    func fallbackFile(for photo: URL) -> URL {
        let hash = SHA256.hash(data: Data(photo.standardizedFileURL.path.utf8)).prefix(12)
        return fallback.appendingPathComponent(hash.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    /// Returns nil when the photo has no saved edits; throws if they exist but cannot be read.
    public func load(for photo: URL) throws -> EditSettings? {
        // Both can exist if the folder changed between writable and read-only; the newest wins.
        let files = [sidecar(for: photo), oldSidecar(for: photo), fallbackFile(for: photo)].compactMap { file -> (URL, Date)? in
            guard let a = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let date = a[.modificationDate] as? Date else { return nil }
            return (file, date)
        }
        if let newest = files.max(by: { $0.1 < $1.1 }) {
            return try JSONDecoder().decode(EditSettings.self, from: Data(contentsOf: newest.0))
        }
        return nil
    }

    public func save(_ settings: EditSettings, for photo: URL) throws {
        let data = try encoder().encode(settings)
        do {
            try data.write(to: sidecar(for: photo), options: .atomic)
        } catch {
            try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
            try data.write(to: fallbackFile(for: photo), options: .atomic)
        }
    }
}

/// Edit settings plus which parts of them to apply. Used for copy/paste and presets.
public struct SettingsBundle: Codable, Equatable {
    public var settings: EditSettings
    public var groups: Set<SettingsGroup>
    public init(settings: EditSettings, groups: Set<SettingsGroup>) {
        // Keep only the chosen parts, so nothing unrelated is stored.
        self.settings = EditSettings().applying(settings, groups: groups, for: nil)
        self.groups = groups
    }
    public func encoded() throws -> Data { try encoder().encode(self) }
    public static func decode(_ data: Data) throws -> SettingsBundle {
        try JSONDecoder().decode(SettingsBundle.self, from: data)
    }
}

public struct Preset: Identifiable, Codable, Equatable {
    public var id = UUID()
    public var name: String
    public var bundle: SettingsBundle
    public init(name: String, bundle: SettingsBundle) { self.name = name; self.bundle = bundle }
}

/// Presets are one JSON file each, so they can be backed up or shared.
public struct PresetStore {
    public let folder: URL
    public init(folder: URL = appSupportFolder.appendingPathComponent("Presets")) { self.folder = folder }

    func file(_ p: Preset) -> URL { folder.appendingPathComponent("\(p.id.uuidString).json") }

    public func all() -> [Preset] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Preset.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func save(_ p: Preset) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try encoder().encode(p).write(to: file(p), options: .atomic)
    }

    public func delete(_ p: Preset) throws {
        #if os(macOS)
        if testFolder == nil { try FileManager.default.trashItem(at: file(p), resultingItemURL: nil); return }
        #endif
        try FileManager.default.removeItem(at: file(p))
    }
}
