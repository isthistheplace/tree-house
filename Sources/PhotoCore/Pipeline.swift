import CoreImage
import Foundation

/// Turns a decoded photo plus settings into the finished image.
/// Order: balance, noise reduction, tone, curves, color, sharpening, geometry, vignette and grain.
public enum Pipeline {
    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!

    /// `image` is the decoded photo at `scale` pixels per full-size pixel.
    static func render(_ image: CIImage, source: PhotoSource, settings s: EditSettings,
                       scale: CGFloat, includeCrop: Bool = true) -> CIImage {
        let extent = image.extent
        let longEdge = max(source.fullSize.width, source.fullSize.height)
        var out = source.balance(image, settings: s)

        if s.noiseReduction > 0 {
            out = out.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": s.noiseReduction / 100 * 0.08 * Double(scale), "inputSharpness": 0.0,
            ]).cropped(to: extent)
        }

        if s.contrast != 0 || s.highlights != 0 || s.shadows != 0 || s.whites != 0 || s.blacks != 0 || s.clarity != 0 {
            var mask = Kernels.mask.apply(extent: extent, arguments: [out])!
            if s.highlights != 0 || s.shadows != 0 || s.clarity != 0 {
                // Edge-preserving blur, so brightening shadows does not leave halos.
                let sigma = max(Double(longEdge * scale) * 0.008, 1.5)
                let fit = Kernels.maskFit.apply(extent: extent, arguments: [mask.blurred(sigma, in: extent)])!
                mask = Kernels.maskApply.apply(extent: extent, arguments: [mask, fit.blurred(sigma, in: extent)])!
            }
            out = Kernels.tone.apply(extent: extent, arguments: [
                out, mask,
                CIVector(x: s.contrast / 100, y: s.highlights / 100, z: s.shadows / 100, w: s.clarity / 100),
                CIVector(x: s.whites / 100, y: s.blacks / 100),
            ])!
        }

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

        if s.sharpening > 0 {
            let radius = 1.2 * Double(scale)
            if radius > 0.25 {
                out = out.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                    "inputRadius": radius, "inputIntensity": s.sharpening / 100 * 1.5,
                ]).cropped(to: extent)
            }
        }

        out = geometry(out, settings: s, includeCrop: includeCrop)

        if s.vignette != 0 || s.grainAmount > 0 {
            let width = Double(longEdge) / 3000 * (0.8 + s.grainSize / 100 * 2.4)
            out = Kernels.finish.apply(extent: out.extent, arguments: [
                out, CIVector(x: out.extent.width, y: out.extent.height), Double(scale), s.vignette / 100,
                CIVector(x: s.grainAmount / 100, y: width, z: s.grainRoughness / 100),
            ])!
        }
        return out
    }

    /// Last step before rounding to `bits` per channel.
    static func dithered(_ image: CIImage, bits: Int) -> CIImage {
        Kernels.dither.apply(extent: image.extent, arguments: [image, Double((1 << bits) - 1)])!
    }

    /// Rotation, flip, straighten and crop. Straightening zooms in just enough
    /// to keep the frame filled, so no empty corners can appear.
    static func geometry(_ image: CIImage, settings s: EditSettings, includeCrop: Bool) -> CIImage {
        var out = image
        switch ((s.quarterTurns % 4) + 4) % 4 {
        case 1: out = out.oriented(.right).atOrigin()
        case 2: out = out.oriented(.down).atOrigin()
        case 3: out = out.oriented(.left).atOrigin()
        default: break
        }
        if s.flipped { out = out.oriented(.upMirrored).atOrigin() }
        if s.straighten != 0 {
            let e = out.extent, a = s.straighten * .pi / 180
            let c = cos(abs(a)), n = sin(abs(a)), r = max(e.width / e.height, e.height / e.width)
            let zoom = c + r * n
            let t = CGAffineTransform(translationX: e.midX, y: e.midY)
                .rotated(by: -a).scaledBy(x: zoom, y: zoom).translatedBy(x: -e.midX, y: -e.midY)
            out = out.clampedToExtent().transformed(by: t).cropped(to: e)
        }
        if includeCrop, !s.crop.isFull {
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
        let f = s.quarterTurns % 2 == 0 ? full : CGSize(width: full.height, height: full.width)
        guard includeCrop else { return f }
        return CGSize(width: max((f.width * s.crop.width).rounded(), 1),
                      height: max((f.height * s.crop.height).rounded(), 1))
    }
}

private extension CIImage {
    func blurred(_ sigma: Double, in extent: CGRect) -> CIImage {
        clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
    }
}
