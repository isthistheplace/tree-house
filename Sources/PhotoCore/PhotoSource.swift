import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PhotoError: LocalizedError {
    case unreadable(String)
    case exportFailed(String)
    public var errorDescription: String? {
        switch self {
        case .unreadable(let n): return "“\(n)” could not be opened as a photo."
        case .exportFailed(let m): return m
        }
    }
}

/// One original file on disk. This is the only place that knows about file
/// types: everything after `decode` works on plain linear-light images. A
/// future video/V-Log source would be another decoder feeding the same pipeline.
public final class PhotoSource {
    public struct AsShot: Equatable {
        public var temperature: Double
        public var tint: Double
        public var isRaw: Bool
        public init(temperature: Double, tint: Double, isRaw: Bool) {
            self.temperature = temperature; self.tint = tint; self.isRaw = isRaw
        }
    }

    public let url: URL
    public let isRaw: Bool
    public let asShot: AsShot
    /// Upright size in pixels, before any edits.
    public let fullSize: CGSize
    public let properties: [CFString: Any]

    private let bitmap: CIImage?
    private let raw: CIRAWFilter?
    private let rawLock = NSLock()

    public init(url: URL) throws {
        self.url = url
        let type = UTType(filenameExtension: url.pathExtension)
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)
        properties = src.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]

        if type?.conforms(to: .rawImage) == true {
            guard let filter = CIRAWFilter(imageURL: url), let image = filter.outputImage,
                  !image.extent.isEmpty, !image.extent.isInfinite else {
                throw PhotoError.unreadable(url.lastPathComponent)
            }
            raw = filter; bitmap = nil; isRaw = true
            fullSize = image.extent.integral.size
            asShot = AsShot(temperature: Double(filter.neutralTemperature),
                            tint: Double(filter.neutralTint), isRaw: true)
        } else {
            guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
                  !image.extent.isEmpty, !image.extent.isInfinite else {
                throw PhotoError.unreadable(url.lastPathComponent)
            }
            raw = nil; isRaw = false
            bitmap = image.atOrigin()
            fullSize = image.extent.integral.size
            asShot = AsShot(temperature: 6500, tint: 0, isRaw: false)
        }
    }

    /// Settings that change the decoded image. Anything else can reuse it.
    func decodeKey(scale: CGFloat, settings: EditSettings) -> String {
        guard isRaw else { return "\(scale)" }
        let wb = settings.whiteBalance
        return "\(scale) \(wb?.temperature ?? 0) \(wb?.tint ?? 0) \(settings.exposure)"
    }

    /// The photo at `scale` (1 = full size). For RAW files this includes white
    /// balance and exposure, which work best on sensor data.
    func decode(scale: CGFloat, settings: EditSettings) -> CIImage? {
        if let raw {
            rawLock.lock(); defer { rawLock.unlock() }
            raw.scaleFactor = Float(scale)
            raw.neutralTemperature = Float(settings.whiteBalance?.temperature ?? asShot.temperature)
            raw.neutralTint = Float(settings.whiteBalance?.tint ?? asShot.tint)
            raw.exposure = Float(settings.exposure)
            return raw.outputImage?.atOrigin()
        }
        guard let bitmap else { return nil }
        if scale >= 1 { return bitmap }
        let w = (fullSize.width * scale).rounded(), h = (fullSize.height * scale).rounded()
        return bitmap.clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale, "inputAspectRatio": 1.0])
            .cropped(to: CGRect(x: 0, y: 0, width: max(w, 1), height: max(h, 1)))
    }

    /// White balance and exposure for files that are not RAW.
    func balance(_ image: CIImage, settings: EditSettings) -> CIImage {
        guard !isRaw else { return image }
        var out = image
        if let wb = settings.whiteBalance, wb.temperature != 6500 || wb.tint != 0 {
            out = out.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: wb.temperature, y: wb.tint),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if settings.exposure != 0 {
            out = out.applyingFilter("CIExposureAdjust", parameters: ["inputEV": settings.exposure])
        }
        return out
    }
}

extension CIImage {
    func atOrigin() -> CIImage {
        let e = extent
        let moved = e.origin == .zero ? self
            : transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y))
        return moved.cropped(to: CGRect(x: 0, y: 0, width: max(e.width.rounded(), 1), height: max(e.height.rounded(), 1)))
    }
}
