import Foundation
import ImageIO

/// How the photo was taken, read from the original file.
public struct ShotDetails: Equatable {
    public var camera: String?, lens: String?, focalLength: String?, aperture: String?, shutter: String?, iso: String?, date: String?
    public init() {}

    public init(_ properties: [CFString: Any]) {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        func text(_ v: Any?) -> String? {
            let t = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            return t?.isEmpty == false ? t : nil
        }
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue.nonZero }
        func short(_ v: Double) -> String { String(format: "%g", (v * 10).rounded() / 10) }
        if let model = text(tiff[kCGImagePropertyTIFFModel]) {
            let make = text(tiff[kCGImagePropertyTIFFMake])?.split(separator: " ").first.map(String.init)
            let name = make.map { $0 == $0.uppercased() && $0.count > 4 ? $0.capitalized : $0 }
            camera = name.map { model.lowercased().hasPrefix($0.lowercased()) ? model : "\($0) \(model)" } ?? model
        }
        lens = text(exif[kCGImagePropertyExifLensModel])
        focalLength = number(exif[kCGImagePropertyExifFocalLength]).map { "\(short($0)) mm" }
        aperture = number(exif[kCGImagePropertyExifFNumber]).map { "f/\(short($0))" }
        shutter = number(exif[kCGImagePropertyExifExposureTime]).map { $0 < 0.3 ? "1/\(Int((1 / $0).rounded())) s" : "\(short($0)) s" }
        iso = ((exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue.nonZero).map { "ISO \(Int($0))" }
        // "2026:12:13 14:03:50"
        if let taken = text(exif[kCGImagePropertyExifDateTimeOriginal]) {
            let read = DateFormatter(); read.locale = Locale(identifier: "en_US_POSIX"); read.dateFormat = "yyyy:MM:dd HH:mm:ss"
            let write = DateFormatter(); write.dateStyle = .long; write.timeStyle = .none
            date = read.date(from: taken).map(write.string)
        }
    }

    public var isEmpty: Bool { self == ShotDetails() }

    func lines(_ o: FrameOptions.Details) -> [String] {
        let gear = [o.camera ? camera : nil, o.lens ? lens : nil].compactMap { $0 }
        let settings = [o.exposure ? focalLength : nil, o.exposure ? aperture : nil, o.exposure ? shutter : nil, o.exposure ? iso : nil, o.date ? date : nil].compactMap { $0 }
        return [gear, settings].filter { !$0.isEmpty }.map { $0.joined(separator: "  ·  ") }
    }
}

private extension Double { var nonZero: Double? { self > 0 && isFinite ? self : nil } }
