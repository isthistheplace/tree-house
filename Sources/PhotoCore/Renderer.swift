import CoreImage
import CoreVideo
import Foundation

public struct Histogram: Equatable {
    public var red = [Float](repeating: 0, count: 256)
    public var green = [Float](repeating: 0, count: 256)
    public var blue = [Float](repeating: 0, count: 256)
    public var brightness = [Float](repeating: 0, count: 256)
    /// Share of pixels (0...1) that are pure black or have a fully blown channel.
    public var clippedShadows = 0.0
    public var clippedHighlights = 0.0
    public init() {}
}

public struct RenderedView {
    public let image: CGImage
    /// Part of the finished photo this image shows: 0...1, top-left origin.
    public let region: CGRect
    public let histogram: Histogram
    /// The whole finished photo, small. Fills in around `image` while zooming and panning.
    public let overview: CGImage?
}

/// Renders previews for one photo at a time. Call from a single background queue.
public final class Renderer {
    public let context = CIContext(options: [
        .workingColorSpace: Pipeline.workingSpace,
        .workingFormat: CIFormat.RGBAh.rawValue,
        .cacheIntermediates: false,
    ])
    private var cache: [(source: PhotoSource, key: String, image: CIImage)] = []
    #if os(iOS)
    /// A full-size RAW takes about 200 MB, and iPhones close apps that use too much memory.
    private static let cachedPixels: CGFloat = 40e6
    #else
    private static let cachedPixels = CGFloat.infinity
    #endif

    public init() {}

    /// Frees the decoded photos; they are read again when needed.
    public func freeMemory() { cache = []; context.clearCaches() }

    /// Decoding is the slow part, so recent decodes are kept in memory.
    func decoded(_ source: PhotoSource, scale: CGFloat, settings: EditSettings) -> CIImage? {
        let key = source.decodeKey(scale: scale, settings: settings)
        cache.removeAll { $0.source !== source }
        if let hit = cache.first(where: { $0.key == key }) { return hit.image }
        guard let image = source.decode(scale: scale, settings: settings) else { return nil }
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_64RGBAHalf,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return image }
        context.render(image, to: buffer, bounds: image.extent, colorSpace: Pipeline.workingSpace)
        let stored = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: Pipeline.workingSpace])
        cache.append((source, key, stored))
        while cache.count > 1, cache.count > 5 || cache.reduce(0, { $0 + $1.image.extent.width * $1.image.extent.height }) > Self.cachedPixels { cache.removeFirst() }
        return stored
    }

    /// The photo at exactly this scale. Files are decoded at a few set sizes and resized from
    /// there, because zooming passes through many scales and decoding RAW for each is slow.
    func base(_ source: PhotoSource, scale: CGFloat, settings: EditSettings) -> CIImage? {
        let step = min(pow(2, (log2(scale) * 2).rounded(.up) / 2), 1)
        guard let image = decoded(source, scale: step, settings: settings) else { return nil }
        let size = CGSize(width: max((source.fullSize.width * scale).rounded(), 1), height: max((source.fullSize.height * scale).rounded(), 1))
        guard size != image.extent.size, scale < 1 else { return image }
        return image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
            "inputScale": size.height / image.extent.height,
            "inputAspectRatio": (size.width / image.extent.width) / (size.height / image.extent.height),
        ]).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// `zoom` is screen pixels per photo pixel. `region` is the visible part, 0...1 from top left.
    /// `display` is the screen's own color space: rendering straight into it means colors
    /// are rounded once, not again when the system converts them for the screen.
    public func view(_ source: PhotoSource, settings: EditSettings, zoom: CGFloat, region: CGRect,
                     includeCrop: Bool = true, showing mask: UUID? = nil, display: CGColorSpace? = nil) -> RenderedView? {
        let scale = min(zoom, 1)
        guard let base = base(source, scale: scale, settings: settings) else { return nil }
        let out = Pipeline.onWhite(Pipeline.render(base, source: source, settings: settings, scale: scale, includeCrop: includeCrop, showing: mask), settings)
        let e = out.extent
        var rect = CGRect(x: region.minX * e.width, y: (1 - region.maxY) * e.height,
                          width: region.width * e.width, height: region.height * e.height).integral
        rect = rect.intersection(e)
        let space = display.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? Pipeline.displayP3
        guard !rect.isEmpty, let image = bitmap(out, rect: rect, space: space) else { return nil }

        let shown = CGRect(x: rect.minX / e.width, y: 1 - rect.maxY / e.height,
                           width: rect.width / e.width, height: rect.height / e.height)
        let (bins, small) = overview(source, settings: settings, scale: scale, includeCrop: includeCrop)
        return RenderedView(image: image, region: shown, histogram: bins, overview: small)
    }

    /// Measures the whole photo, also when zoomed in.
    private func overview(_ source: PhotoSource, settings: EditSettings, scale: CGFloat, includeCrop: Bool) -> (Histogram, CGImage?) {
        let small = min(640 / max(source.fullSize.width, source.fullSize.height), scale)
        guard let base = base(source, scale: small, settings: settings) else { return (Histogram(), nil) }
        let out = Pipeline.render(base, source: source, settings: settings, scale: small, includeCrop: includeCrop)
        guard let image = bitmap(out, rect: out.extent, space: Pipeline.displayP3, dither: false),
              let data = image.dataProvider?.data as Data? else { return (Histogram(), nil) }
        // Parts outside a shaped crop are transparent, and not part of the photo.
        let shaped = includeCrop && settings.shape != .rectangle
        let picture = shaped ? bitmap(Pipeline.onWhite(out, settings), rect: out.extent, space: Pipeline.displayP3, dither: false) : image
        return (Self.histogram(data, skippingClear: shaped), picture)
    }

    private func bitmap(_ image: CIImage, rect: CGRect, space: CGColorSpace, dither: Bool = true) -> CGImage? {
        let w = Int(rect.width), h = Int(rect.height), row = w * 4
        var data = Data(count: row * h)
        data.withUnsafeMutableBytes {
            context.render(dither ? Pipeline.dithered(image, bits: 8) : image, toBitmap: $0.baseAddress!, rowBytes: row, bounds: rect,
                           format: .RGBA8, colorSpace: space)
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func histogram(_ data: Data, skippingClear: Bool = false) -> Histogram {
        var r = [Int](repeating: 0, count: 256), g = r, b = r, l = r, dark = 0, bright = 0, n = 0
        data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            for i in stride(from: 0, to: p.count - 3, by: 4) where !skippingClear || p[i + 3] > 250 {
                let x = Int(p[i]), y = Int(p[i + 1]), z = Int(p[i + 2])
                r[x] += 1; g[y] += 1; b[z] += 1; n += 1
                l[min((x * 229 + y * 692 + z * 79 + 500) / 1000, 255)] += 1
                if x == 0 && y == 0 && z == 0 { dark += 1 }
                if x == 255 || y == 255 || z == 255 { bright += 1 }
            }
        }
        // Scale to the tallest inner bin so clipped ends do not flatten the graph.
        func scaled(_ bins: [Int], _ peak: Int) -> [Float] { bins.map { min(Float($0) / Float(max(peak, 1)), 1) } }
        let peak = [r, g, b].compactMap { $0[1..<255].max() }.max() ?? 1
        var out = Histogram()
        out.red = scaled(r, peak); out.green = scaled(g, peak); out.blue = scaled(b, peak)
        out.brightness = scaled(l, l[1..<255].max() ?? 1)
        out.clippedShadows = Double(dark) / Double(max(n, 1))
        out.clippedHighlights = Double(bright) / Double(max(n, 1))
        return out
    }

    /// Finds the white balance that makes the clicked spot neutral grey.
    /// `point` is in the original photo, 0...1 from top left.
    public func whiteBalance(neutralAt point: CGPoint, source: PhotoSource, settings: EditSettings) -> WhiteBalance? {
        let scale = min(800 / max(source.fullSize.width, source.fullSize.height), 1)

        func sample(_ mired: Double, _ tint: Double) -> (Double, Double)? {
            var s = settings
            s.exposure = 0
            s.whiteBalance = WhiteBalance(temperature: 1e6 / mired, tint: tint, reference: source.asShot)
            guard let image = source.decode(scale: scale, settings: s) else { return nil }
            let shown = source.balance(image, settings: s)
            let e = shown.extent
            let spot = CGRect(x: point.x * e.width - 2, y: (1 - point.y) * e.height - 2, width: 5, height: 5).integral.intersection(e)
            guard !spot.isEmpty else { return nil }
            let avg = shown.applyingFilter("CIAreaAverage", parameters: ["inputExtent": CIVector(cgRect: spot)])
            var px = [Float](repeating: 0, count: 4)
            context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: Pipeline.workingSpace)
            let r = Double(px[0]), g = Double(px[1]), b = Double(px[2])
            guard min(r, g, b) > 1e-4 else { return nil }
            return (log(r / b), log(g * g / (r * b)))
        }

        let low = 1e6 / 12000, high = 1e6 / 2000
        var m = 1e6 / (settings.whiteBalance?.temperature ?? source.asShot.temperature)
        var t = settings.whiteBalance?.tint ?? source.asShot.tint
        m = min(max(m, low), high)
        guard var e = sample(m, t) else { return nil }
        for _ in 0..<8 where abs(e.0) + abs(e.1) > 0.004 {
            let dm = m + 8 > high ? -8.0 : 8.0, dt = t + 5 > 150 ? -5.0 : 5.0
            guard let a = sample(m + dm, t), let b = sample(m, t + dt) else { break }
            let j00 = (a.0 - e.0) / dm, j10 = (a.1 - e.1) / dm
            let j01 = (b.0 - e.0) / dt, j11 = (b.1 - e.1) / dt
            let det = j00 * j11 - j01 * j10
            guard abs(det) > 1e-12 else { break }
            let nm = min(max(m - (e.0 * j11 - e.1 * j01) / det, low), high)
            let nt = min(max(t - (e.1 * j00 - e.0 * j10) / det, -150), 150)
            guard let next = sample(nm, nt) else { break }
            // Stop if a step makes things worse.
            if abs(next.0) + abs(next.1) >= abs(e.0) + abs(e.1) { break }
            m = nm; t = nt; e = next
        }
        return WhiteBalance(temperature: (1e6 / m).rounded(), tint: t.rounded(), reference: source.asShot)
    }

    /// The photo's color at a spot, as a color range mask compares it. `point` is in the original photo.
    public func color(at point: CGPoint, source: PhotoSource, settings: EditSettings) -> [Double]? {
        let scale = min(800 / max(source.fullSize.width, source.fullSize.height), 1)
        guard let image = base(source, scale: scale, settings: settings).map({ source.balance($0, settings: settings) }) else { return nil }
        let e = image.extent
        let spot = CGRect(x: point.x * e.width - 1, y: (1 - point.y) * e.height - 1, width: 3, height: 3).integral.intersection(e)
        guard !spot.isEmpty else { return nil }
        var px = [Float](repeating: 0, count: 4)
        context.render(image.applyingFilter("CIAreaAverage", parameters: ["inputExtent": CIVector(cgRect: spot)]), toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: Pipeline.workingSpace)
        return px[0..<3].map { pow(min(max(Double($0), 0), 1), 1 / 2.2) }
    }
}
