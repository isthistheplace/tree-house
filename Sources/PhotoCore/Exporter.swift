import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ExportOptions: Codable, Equatable {
    public enum Format: String, Codable, CaseIterable, Identifiable {
        case jpeg = "JPEG", heic = "HEIC", png = "PNG", tiff = "TIFF (16-bit)"
        public var id: String { rawValue }
        public var type: UTType { [.jpeg: .jpeg, .heic: .heic, .png: .png, .tiff: .tiff][self]! }
        public var fileExtension: String { [.jpeg: "jpg", .heic: "heic", .png: "png", .tiff: "tif"][self]! }
        public var hasQuality: Bool { self == .jpeg || self == .heic }
    }
    public enum Space: String, Codable, CaseIterable, Identifiable {
        case sRGB = "sRGB (web, sharing)", displayP3 = "Display P3 (wide color)"
        public var id: String { rawValue }
        var cg: CGColorSpace { CGColorSpace(name: self == .sRGB ? CGColorSpace.sRGB : CGColorSpace.displayP3)! }
    }
    public var format = Format.jpeg
    public var quality = 0.92
    public var space = Space.sRGB
    /// Longest side in pixels; nil keeps full size.
    public var longEdge: Int?
    public var keepCameraInfo = true
    public var keepLocation = false
    public init() {}
}

public enum Exporter {
    public static func export(_ source: PhotoSource, settings: EditSettings, options: ExportOptions,
                              to url: URL, context: CIContext) throws {
        guard url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
                != source.url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased() else {
            throw PhotoError.exportFailed("That would replace the original photo. Choose another name.")
        }
        let size = Pipeline.outputSize(source.fullSize, settings: settings)
        var scale: CGFloat = 1
        if let edge = options.longEdge, edge > 0 { scale = min(CGFloat(edge) / max(size.width, size.height), 1) }

        guard let base = source.decode(scale: scale, settings: settings) else {
            throw PhotoError.unreadable(source.url.lastPathComponent)
        }
        let out = Pipeline.render(base, source: source, settings: settings, scale: scale)
        let deep = options.format == .tiff || options.format == .png
        guard let cg = context.createCGImage(out, from: out.extent, format: deep ? .RGBA16 : .RGBA8,
                                             colorSpace: options.space.cg) else {
            throw PhotoError.exportFailed("The photo could not be rendered.")
        }

        // Write to a temporary file first so a failure never leaves a broken photo behind.
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(options.format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, options.format.type.identifier as CFString, 1, nil) else {
            throw PhotoError.exportFailed("Could not write to that folder.")
        }
        var props: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if options.format.hasQuality { props[kCGImageDestinationLossyCompressionQuality] = options.quality }
        if options.keepCameraInfo {
            if var exif = source.properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                exif[kCGImagePropertyExifPixelXDimension] = cg.width
                exif[kCGImagePropertyExifPixelYDimension] = cg.height
                exif[kCGImagePropertyExifMakerNote] = nil
                exif[kCGImagePropertyExifColorSpace] = nil
                props[kCGImagePropertyExifDictionary] = exif
            }
            if let tiff = source.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                let keep = [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime,
                            kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright]
                props[kCGImagePropertyTIFFDictionary] = tiff.filter { keep.contains($0.key) }
            }
        }
        if options.keepLocation, let gps = source.properties[kCGImagePropertyGPSDictionary] {
            props[kCGImagePropertyGPSDictionary] = gps
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw PhotoError.exportFailed("The file could not be saved. Check the disk has free space.")
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
    }
}
