import AppKit
import CoreImage
import Foundation

/// An optional frame added around the finished photo on export.
public struct FrameOptions: Codable, Equatable {
    public enum Style: String, Codable, CaseIterable, Identifiable {
        case none = "None", border = "Border", polaroid = "Polaroid"
        public var id: String { rawValue }
    }
    public enum Paper: String, Codable, CaseIterable, Identifiable {
        case white = "White", cream = "Cream", sage = "Sage", black = "Black"
        public var id: String { rawValue }
        /// sRGB, 0...1.
        public var rgb: (Double, Double, Double) {
            switch self {
            case .white: return (1, 1, 1)
            case .cream: return (0.976, 0.965, 0.933)
            case .sage: return (0.847, 0.882, 0.816)
            case .black: return (0.06, 0.06, 0.06)
            }
        }
    }
    public var style = Style.none
    public var paper = Paper.white
    /// Frame width as a percentage of the photo's shorter side.
    public var width = 6.0
    /// Written below the photo on polaroid frames.
    public var caption = ""
    public init() {}

    /// Size of the framed photo and where the photo sits in it (bottom-left origin).
    public func layout(photo: CGSize) -> (outer: CGSize, photo: CGRect) {
        guard style != .none else { return (photo, CGRect(origin: .zero, size: photo)) }
        let side = (min(photo.width, photo.height) * width / 100).rounded()
        let bottom = style == .polaroid ? (side * 3.8).rounded() : side
        return (CGSize(width: photo.width + 2 * side, height: photo.height + side + bottom),
                CGRect(x: side, y: bottom, width: photo.width, height: photo.height))
    }

    /// `image` must start at the origin.
    func apply(to image: CIImage) -> CIImage {
        guard style != .none else { return image }
        let (outer, spot) = layout(photo: image.extent.size)
        let c = paper.rgb, all = CGRect(origin: .zero, size: outer)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sheet = CIImage(color: CIColor(red: c.0, green: c.1, blue: c.2, colorSpace: space)!).cropped(to: all)
        var out = image.transformed(by: CGAffineTransform(translationX: spot.minX, y: spot.minY)).composited(over: sheet)
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if style == .polaroid, !text.isEmpty, let ink = captionImage(text, size: CGSize(width: spot.width, height: spot.minY)) {
            out = ink.transformed(by: CGAffineTransform(translationX: spot.minX, y: 0)).composited(over: out)
        }
        return out.cropped(to: all)
    }

    private func captionImage(_ text: String, size: CGSize) -> CIImage? {
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0, let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func line(_ points: CGFloat) -> CTLine {
            let font = NSFont(name: "TimesNewRomanPS-ItalicMT", size: points * 1.1) ?? NSFont.systemFont(ofSize: points)
            let ink: CGFloat = paper == .black ? 0.92 : 0.2
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: NSColor(srgbRed: ink, green: ink, blue: ink, alpha: 1)]))
        }
        // Shrink long captions to fit on one line.
        var points = size.height * 0.3
        let natural = CTLineGetTypographicBounds(line(points), nil, nil, nil)
        if natural > size.width * 0.94 { points *= size.width * 0.94 / natural }
        let l = line(points)
        ctx.textPosition = CGPoint(x: (size.width - CTLineGetTypographicBounds(l, nil, nil, nil)) / 2,
                                   y: size.height * 0.5 - points * 0.3)
        CTLineDraw(l, ctx)
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }
}
