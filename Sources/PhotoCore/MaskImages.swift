import CoreImage
import Foundation
import Vision

/// Draws masks: 1 where the adjustments apply in full, 0 where they do not.
/// `image` is the photo before tone and color edits, so masks hold still while those change.
enum MaskImages {
    static func make(_ m: Mask, image: CIImage, source: PhotoSource, scale: CGFloat) -> CIImage {
        let e = image.extent
        let long = Double(max(e.width, e.height))
        var out: CIImage
        switch m.kind {
        case .brush: out = CIImage.black.cropped(to: e)
        case .subject: out = source.subjectMask().map { Kernels.spreadMask.apply(extent: e, arguments: [stretch($0, to: e)])! } ?? CIImage.black.cropped(to: e)
        case .linear: out = band(m.area, extent: e, gradient: true)
        case .radial: out = ellipse(m.area, extent: e)
        case .brightness:
            out = smooth(Kernels.rangeMask.apply(extent: e, arguments: [image, m.low / 100, m.high / 100, 0.02 + m.area.feather / 100 * 0.3])!, long)
        case .color:
            guard let c = m.color, c.count == 3 else { out = CIImage.black.cropped(to: e); break }
            out = smooth(Kernels.colorMask.apply(extent: e, arguments: [image, CIVector(x: c[0], y: c[1], z: c[2]), m.tolerance / 100])!, long)
        }
        if !m.strokes.isEmpty, let paint = source.brush.image(m.id, m.strokes, aspect: source.fullSize) {
            out = Kernels.paintMask.apply(extent: e, arguments: [out, stretch(paint, to: e)])!
        }
        return m.inverted ? Kernels.invertMask.apply(extent: e, arguments: [out])! : out
    }

    /// 1 inside, easing to 0 at the edge.
    static func ellipse(_ a: Area, extent e: CGRect) -> CIImage {
        Kernels.areaMask.apply(extent: e, arguments: [place(a, e), shape(a, e), 0.0])!
    }
    /// A gradient from one side to the other, or a band that is 1 in the middle.
    static func band(_ a: Area, extent e: CGRect, gradient: Bool) -> CIImage {
        Kernels.areaMask.apply(extent: e, arguments: [place(a, e), shape(a, e), gradient ? 1.0 : 2.0])!
    }
    private static func place(_ a: Area, _ e: CGRect) -> CIVector {
        let t = a.angle * .pi / 180
        return CIVector(x: a.x * e.width, y: (1 - a.y) * e.height, z: cos(t), w: sin(t))
    }
    private static func shape(_ a: Area, _ e: CGRect) -> CIVector {
        let long = max(e.width, e.height)
        return CIVector(x: max(a.radiusX * long, 0.5), y: max(a.radiusY * long, 0.5), z: max(a.feather / 100, 0.01))
    }

    private static func stretch(_ i: CIImage, to e: CGRect) -> CIImage {
        i.clampedToExtent().transformed(by: CGAffineTransform(scaleX: e.width / i.extent.width, y: e.height / i.extent.height)).cropped(to: e)
    }
    /// Range masks follow single pixels, which would show as speckles.
    private static func smooth(_ i: CIImage, _ long: Double) -> CIImage {
        i.clampedToExtent().applyingGaussianBlur(sigma: max(long * 0.0012, 0.6)).cropped(to: i.extent)
    }
}

/// Turns brush strokes into a soft picture with two parts: how much is painted in, and how much
/// of what lies below is kept. Strokes already drawn are reused, so painting stays quick.
final class BrushRaster {
    private struct Entry {
        var strokes: [BrushStroke]
        var keep: [Float], add: [Float] // all finished strokes
        var live: [Float] // the newest stroke
        var image: CIImage
    }
    private var entries: [UUID: Entry] = [:]
    private let lock = NSLock()
    private static let longEdge = 2048.0

    func image(_ id: UUID, _ strokes: [BrushStroke], aspect: CGSize) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        guard let last = strokes.last else { return nil }
        let long = Double(max(aspect.width, aspect.height)), k = Self.longEdge / long
        let w = max(Int(Double(aspect.width) * k), 1), h = max(Int(Double(aspect.height) * k), 1)
        if let e = entries[id], e.strokes == strokes { return e.image }

        var keep: [Float], add: [Float], live: [Float], from = 0
        let old = entries[id]
        entries[id] = nil // so the arrays below are changed in place, not copied
        if let old, old.strokes.count == strokes.count, old.strokes.dropLast() == strokes.dropLast(),
           let was = old.strokes.last, was.radius == last.radius, was.softness == last.softness, was.erase == last.erase,
           last.points.starts(with: was.points) {
            (keep, add, live) = (old.keep, old.add, old.live)
            from = max(was.points.count / 2 - 1, 0)
        } else {
            let blank = [Float](repeating: 0, count: w * h)
            var done = 0
            if let old, old.strokes.count < strokes.count, strokes.starts(with: old.strokes) {
                (keep, add) = (old.keep, old.add)
                Self.merge(old.live, erase: old.strokes.last!.erase, &keep, &add)
                done = old.strokes.count
            } else { keep = [Float](repeating: 1, count: w * h); add = blank }
            for s in strokes[done..<(strokes.count - 1)] {
                var layer = blank
                Self.draw(s, from: 0, w, h, &layer)
                Self.merge(layer, erase: s.erase, &keep, &add)
            }
            live = blank
        }
        Self.draw(last, from: from, w, h, &live)

        var k2 = keep, a2 = add
        Self.merge(live, erase: last.erase, &k2, &a2)
        var pixels = Data(count: w * h * 8)
        pixels.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: Float.self)
            for i in 0..<w * h { p[i * 2] = a2[i]; p[i * 2 + 1] = k2[i] }
        }
        let image = CIImage(bitmapData: pixels, bytesPerRow: w * 8, size: CGSize(width: w, height: h), format: .RGf, colorSpace: nil)
        entries[id] = Entry(strokes: strokes, keep: keep, add: add, live: live, image: image)
        if entries.count > 6, let other = entries.keys.first(where: { $0 != id }) { entries[other] = nil }
        return image
    }

    private static func merge(_ s: [Float], erase: Bool, _ keep: inout [Float], _ add: inout [Float]) {
        for i in s.indices where s[i] > 0 {
            let r = 1 - s[i]
            keep[i] *= r
            add[i] = erase ? add[i] * r : 1 - (1 - add[i]) * r
        }
    }

    /// Adds the pieces from point `from` on. Overlaps within one stroke do not build up.
    private static func draw(_ s: BrushStroke, from: Int, _ w: Int, _ h: Int, _ out: inout [Float]) {
        let n = s.points.count / 2
        guard n > 0 else { return }
        let r = max(Float(s.radius * longEdge), 0.75), inner = r * Float(1 - min(max(s.softness, 0), 100) / 100 * 0.98)
        func point(_ i: Int) -> (Float, Float) { (Float(s.points[i * 2] * Double(w)), Float(s.points[i * 2 + 1] * Double(h))) }
        out.withUnsafeMutableBufferPointer { out in
            for i in min(from, n - 1)..<max(n - 1, min(from, n - 1) + 1) {
                let a = point(i), b = point(min(i + 1, n - 1))
                let dx = b.0 - a.0, dy = b.1 - a.1, len2 = max(dx * dx + dy * dy, 1e-6)
                let x0 = max(Int(min(a.0, b.0) - r), 0), x1 = min(Int(max(a.0, b.0) + r) + 1, w - 1)
                let y0 = max(Int(min(a.1, b.1) - r), 0), y1 = min(Int(max(a.1, b.1) + r) + 1, h - 1)
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 {
                    let py = Float(y) + 0.5 - a.1
                    for x in x0...x1 {
                        let px = Float(x) + 0.5 - a.0
                        let t = min(max((px * dx + py * dy) / len2, 0), 1)
                        let ex = px - t * dx, ey = py - t * dy, d2 = ex * ex + ey * ey
                        guard d2 < r * r else { continue }
                        let u = min(max((r - d2.squareRoot()) / max(r - inner, 0.5), 0), 1)
                        let v = u * u * (3 - 2 * u)
                        if v > out[y * w + x] { out[y * w + x] = v }
                    }
                }
            }
        }
    }
}

extension PhotoSource {
    /// Finds people, animals and other main subjects, on this Mac. Nil if nothing stands out.
    public func subjectMask() -> CIImage? {
        subjectLock.lock(); defer { subjectLock.unlock() }
        if let known = subject { return known.image }
        var found: CIImage?
        let scale = min(1600 / max(fullSize.width, fullSize.height), 1)
        if let image = decode(scale: scale, settings: EditSettings()),
           let cg = Self.probe.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) {
            let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: cg)
            if (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
               let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) {
                found = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            }
        }
        subject = (found, true)
        return found
    }
}
