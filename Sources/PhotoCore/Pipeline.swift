import CoreImage
import Foundation
import simd

/// Turns a decoded photo plus settings into the finished image.
/// Order: balance, noise reduction, tone, curves, color, color wheels, masks, sharpening, blurs,
/// geometry, vignette and grain, shape.
public enum Pipeline {
    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!

    /// `image` is the decoded photo at `scale` pixels per full-size pixel.
    static func render(_ image: CIImage, source: PhotoSource, settings s: EditSettings,
                       scale: CGFloat, includeCrop: Bool = true, showing shownMask: UUID? = nil) -> CIImage {
        let extent = image.extent
        let longEdge = max(source.fullSize.width, source.fullSize.height)
        var out = source.balance(image, settings: s)

        if s.noiseReduction > 0 {
            out = out.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": s.noiseReduction / 100 * 0.08 * Double(scale), "inputSharpness": 0.0,
            ]).cropped(to: extent)
        }

        let untouched = out // what masks measure brightness and color on
        out = tone(out, contrast: s.contrast, highlights: s.highlights, shadows: s.shadows, whites: s.whites, blacks: s.blacks,
                   clarity: s.clarity, longEdge: longEdge * scale)

        if !s.curves.isIdentity {
            out = out.applyingFilter("CIColorCurves", parameters: [
                "inputCurvesData": CurveMath.table(s.curves),
                "inputCurvesDomain": CIVector(x: 0, y: 1),
                "inputColorSpace": displayP3,
            ])
        }

        let mixer = s.bands.contains { $0 != BandAdjustment() }
        if s.vibrance != 0 || s.saturation != 0 || mixer {
            func pack(_ key: KeyPath<BandAdjustment, Double>, _ from: Int) -> CIVector {
                let b = s.bands.map { $0[keyPath: key] / 100 }
                return CIVector(x: b[from], y: b[from + 1], z: b[from + 2], w: b[from + 3])
            }
            out = Kernels.color.apply(extent: extent, arguments: [
                out, s.vibrance / 100, s.saturation / 100,
                pack(\.hue, 0), pack(\.hue, 4), pack(\.saturation, 0), pack(\.saturation, 4),
                pack(\.luminance, 0), pack(\.luminance, 4),
            ])!
        }

        if !s.grade.isNeutral { out = graded(out, s.grade) }

        for m in s.masks where (m.isOn && m.adjust != LocalAdjustments()) || m.id == shownMask {
            let mask = MaskImages.make(m, image: untouched, source: source, scale: scale)
            if m.isOn, m.adjust != LocalAdjustments() { out = local(out, m.adjust, mask: mask, longEdge: longEdge * scale) }
        }

        if s.sharpening > 0 {
            let radius = 1.2 * Double(scale)
            if radius > 0.25 {
                out = out.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                    "inputRadius": radius, "inputIntensity": s.sharpening / 100 * 1.5,
                ]).cropped(to: extent)
            }
        }

        for b in s.blurs where b.isOn && b.amount > 0 { out = blurred(out, b, source: source) }

        if let m = s.masks.first(where: { $0.id == shownMask }) {
            out = Kernels.tint.apply(extent: extent, arguments: [out, MaskImages.make(m, image: untouched, source: source, scale: scale)])!
        }

        out = geometry(out, full: source.fullSize, settings: s, includeCrop: includeCrop)

        if s.vignette != 0 || s.grainAmount > 0 {
            let width = Double(longEdge) / 3000 * (0.8 + s.grainSize / 100 * 2.4)
            out = Kernels.finish.apply(extent: out.extent, arguments: [
                out, CIVector(x: out.extent.width, y: out.extent.height), Double(scale), s.vignette / 100,
                CIVector(x: s.grainAmount / 100, y: width, z: s.grainRoughness / 100),
            ])!
        }
        if includeCrop, s.shape != .rectangle, let stencil = s.shape.stencil(out.extent.size) {
            out = out.applyingFilter("CIBlendWithMask", parameters: ["inputMaskImage": stencil, "inputBackgroundImage": CIImage.clear.cropped(to: out.extent)])
                .cropped(to: out.extent)
        }
        return out
    }

    /// Fills the see-through parts around a shaped crop.
    static func onWhite(_ image: CIImage, _ s: EditSettings) -> CIImage {
        s.shape == .rectangle ? image : image.composited(over: CIImage.white.cropped(to: image.extent)).cropped(to: image.extent)
    }

    private static func tone(_ image: CIImage, contrast: Double, highlights: Double, shadows: Double, whites: Double = 0,
                             blacks: Double = 0, clarity: Double, longEdge: CGFloat) -> CIImage {
        guard contrast != 0 || highlights != 0 || shadows != 0 || whites != 0 || blacks != 0 || clarity != 0 else { return image }
        let extent = image.extent
        var mask = Kernels.mask.apply(extent: extent, arguments: [image])!
        if highlights != 0 || shadows != 0 || clarity != 0 {
            // Edge-preserving blur, so brightening shadows does not leave halos.
            let sigma = max(Double(longEdge) * 0.008, 1.5)
            let fit = Kernels.maskFit.apply(extent: extent, arguments: [mask.blurred(sigma, in: extent)])!
            mask = Kernels.maskApply.apply(extent: extent, arguments: [mask, fit.blurred(sigma, in: extent)])!
        }
        return Kernels.tone.apply(extent: extent, arguments: [
            image, mask, CIVector(x: contrast / 100, y: highlights / 100, z: shadows / 100, w: clarity / 100),
            CIVector(x: whites / 100, y: blacks / 100),
        ])!
    }

    private static func graded(_ image: CIImage, _ g: ColorGrade) -> CIImage {
        func pack(_ w: ColorWheel) -> CIVector {
            let c = w.tint.map { $0 * w.amount / 100 * 0.35 }
            return CIVector(x: c[0], y: c[1], z: c[2], w: w.luminance / 100)
        }
        return Kernels.grade.apply(extent: image.extent, arguments: [
            image, pack(g.shadows), pack(g.midtones), pack(g.highlights), CIVector(x: g.blending / 100, y: g.balance / 100)])!
    }

    /// Adjusts the whole picture, then keeps the result only where the mask says so.
    private static func local(_ image: CIImage, _ a: LocalAdjustments, mask: CIImage, longEdge: CGFloat) -> CIImage {
        let extent = image.extent
        var out = tone(image, contrast: a.contrast, highlights: a.highlights, shadows: a.shadows, clarity: a.clarity, longEdge: longEdge)
        if a.exposure != 0 || a.saturation != 0 || a.temperature != 0 || a.tint != 0 {
            out = Kernels.local.apply(extent: extent, arguments: [
                out, CIVector(x: a.exposure, y: a.saturation / 100, z: a.temperature / 100, w: a.tint / 100)])!
        }
        if a.blur > 0 { out = variableBlur(out, mask: mask, radius: a.blur / 100 * 0.02 * Double(longEdge)) }
        return Kernels.blend.apply(extent: extent, arguments: [image, out, mask])!
    }

    /// Blurs in full where the mask is 1 and not at all where it is 0.
    private static func variableBlur(_ image: CIImage, mask: CIImage, radius: Double) -> CIImage {
        image.clampedToExtent().applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": mask.clampedToExtent(), "inputRadius": max(radius, 0.1)])
            .cropped(to: image.extent)
    }

    private static func blurred(_ image: CIImage, _ b: Blur, source: PhotoSource) -> CIImage {
        let e = image.extent, long = Double(max(e.width, e.height))
        // Squared, so the lower half of the slider gives fine control.
        let t = b.amount / 100, strength = t * t
        let centre = CIVector(x: b.area.x * e.width, y: (1 - b.area.y) * e.height)
        switch b.kind {
        case .soft: return image.blurred(max(strength * 0.03 * long, 0.1), in: e)
        case .radial, .tiltShift:
            let clear = b.kind == .radial ? MaskImages.ellipse(b.area, extent: e) : MaskImages.band(b.area, extent: e, gradient: false)
            return variableBlur(image, mask: Kernels.invertMask.apply(extent: e, arguments: [clear])!, radius: strength * 0.04 * long)
        case .background:
            var m = Mask(.subject); m.id = b.id
            let subject = MaskImages.make(m, image: image, source: source, scale: 1)
            let rest = Kernels.weigh.apply(extent: e, arguments: [image, subject])!.blurred(max(strength * 0.03 * long, 0.1), in: e)
            return Kernels.blend.apply(extent: e, arguments: [Kernels.unweigh.apply(extent: e, arguments: [rest, image])!, image, subject])!
        case .motion:
            return image.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [
                "inputRadius": max(strength * 0.05 * long, 0.1), "inputAngle": -b.area.angle * .pi / 180]).cropped(to: e)
        case .spin: return sweep(image, centre, angle: strength * 0.8, stretch: 0)
        case .zoom: return sweep(image, centre, angle: 0, stretch: strength * 0.8)
        }
    }

    private static func sweep(_ image: CIImage, _ centre: CIVector, angle: Double, stretch: Double) -> CIImage {
        func pass(_ i: CIImage, _ angle: Double, _ stretch: Double) -> CIImage {
            let c = CGPoint(x: centre.x, y: centre.y)
            return Kernels.sweep.apply(extent: image.extent, roiCallback: { _, r in
                // Every spot the path can reach from any corner of this piece.
                let steps = stride(from: -0.5, through: 0.5, by: 0.125)
                return bounds(of: steps.flatMap { t in
                    grid(r, 3).map { p in
                        let a = angle * t, k = exp(stretch * t), x = Double(p.x - c.x), y = Double(p.y - c.y)
                        return CGPoint(x: Double(c.x) + (x * cos(a) - y * sin(a)) * k, y: Double(c.y) + (x * sin(a) + y * cos(a)) * k)
                    }
                }, margin: 4)
            }, arguments: [i.clampedToExtent(), centre, angle, stretch])!
        }
        return pass(pass(image, angle, stretch), angle / 24, stretch / 24)
    }

    private static func grid(_ r: CGRect, _ n: Int) -> [CGPoint] {
        (0..<n * n).map { CGPoint(x: r.minX + r.width * CGFloat($0 % n) / CGFloat(n - 1), y: r.minY + r.height * CGFloat($0 / n) / CGFloat(n - 1)) }
    }
    private static func bounds(of p: [CGPoint], margin: CGFloat) -> CGRect {
        let x = p.map(\.x), y = p.map(\.y)
        let r = CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        return r.insetBy(dx: -margin - r.width * 0.03, dy: -margin - r.height * 0.03).integral
    }

    /// Last step before rounding to `bits` per channel.
    static func dithered(_ image: CIImage, bits: Int) -> CIImage {
        Kernels.dither.apply(extent: image.extent, arguments: [image, Double((1 << bits) - 1)])!
    }

    /// Rotation, flip, distortion and crop.
    static func geometry(_ image: CIImage, full: CGSize, settings s: EditSettings, includeCrop: Bool) -> CIImage {
        var out = image
        switch ((s.quarterTurns % 4) + 4) % 4 {
        case 1: out = out.oriented(.right).atOrigin()
        case 2: out = out.oriented(.down).atOrigin()
        case 3: out = out.oriented(.left).atOrigin()
        default: break
        }
        if s.flipped { out = out.oriented(.upMirrored).atOrigin() }
        let corners = includeCrop && s.corners != nil
        let map = GeometryMap(full: full, settings: s, includeCrop: corners)
        if map.needsWarp {
            let e = out.extent, h = map.toFrame.transpose
            let size = corners ? CGSize(width: max((map.output.width * e.width / map.frame.width).rounded(), 1),
                                        height: max((map.output.height * e.height / map.frame.height).rounded(), 1)) : e.size
            func vector(_ v: SIMD3<Double>) -> CIVector { CIVector(x: v.x, y: v.y, z: v.z) }
            out = Kernels.warp.apply(extent: CGRect(origin: .zero, size: size), roiCallback: { _, r in
                bounds(of: grid(r, 9).map { p in
                    let q = map.source(SIMD2(Double(p.x / size.width), Double(1 - p.y / size.height)))
                    return CGPoint(x: q.x * e.width, y: (1 - q.y) * e.height)
                }, margin: 4)
            }, arguments: [
                out.clampedToExtent(), CIVector(x: e.width, y: e.height, z: size.width, w: size.height),
                CIVector(x: map.rotation.x, y: map.rotation.y, z: map.scale.x, w: map.scale.y),
                CIVector(x: map.perspective.x, y: map.perspective.y, z: map.bulge, w: map.swirl), map.swirlRadius,
                vector(h.columns.0), vector(h.columns.1), vector(h.columns.2),
            ])!
        }
        if includeCrop, !corners, !s.crop.isFull {
            let e = out.extent
            let x0 = (s.crop.x * e.width).rounded(), x1 = ((s.crop.x + s.crop.width) * e.width).rounded()
            let y0 = ((1 - s.crop.y - s.crop.height) * e.height).rounded(), y1 = ((1 - s.crop.y) * e.height).rounded()
            out = out.cropped(to: CGRect(x: x0, y: y0, width: max(x1 - x0, 1), height: max(y1 - y0, 1))
                .intersection(e)).atOrigin()
        }
        return out
    }

    /// Size of the finished photo in full-size pixels.
    public static func outputSize(_ full: CGSize, settings s: EditSettings, includeCrop: Bool = true) -> CGSize {
        GeometryMap(full: full, settings: s, includeCrop: includeCrop).output
    }
}

extension ColorWheel {
    /// The wheel's color with its brightness taken out, so adding it changes only the color.
    var tint: [Double] {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = [0.0, 4.0, 2.0].map { min(max(abs((h + $0).truncatingRemainder(dividingBy: 6) - 3) - 1, 0), 1) }
        let y = c[0] * 0.2290 + c[1] * 0.6917 + c[2] * 0.0793
        return c.map { $0 - y }
    }
}

private extension CIImage {
    func blurred(_ sigma: Double, in extent: CGRect) -> CIImage {
        clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
    }
}
