import CoreGraphics
import CoreImage
import Foundation

/// Outline of the finished picture. Outside it, PNG files are see-through and others are white.
public enum CropShape: String, Codable, CaseIterable, Identifiable {
    case rectangle = "Rectangle", rounded = "Rounded", oval = "Oval", arch = "Arch", hexagon = "Hexagon", diamond = "Diamond"
    public var id: String { rawValue }

    /// Top-left origin, as on screen.
    public func path(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        func polygon(_ points: [(CGFloat, CGFloat)]) {
            p.addLines(between: points.map { CGPoint(x: r.minX + $0.0 * r.width, y: r.minY + $0.1 * r.height) })
            p.closeSubpath()
        }
        switch self {
        case .rectangle: p.addRect(r)
        case .rounded:
            let k = min(r.width, r.height) * 0.1
            p.addRoundedRect(in: r, cornerWidth: k, cornerHeight: k)
        case .oval: p.addEllipse(in: r)
        case .arch:
            let h = min(r.width / 2, r.height)
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + h))
            let k: CGFloat = 0.5523, w = r.width / 2
            p.addCurve(to: CGPoint(x: r.midX, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + h * (1 - k)), control2: CGPoint(x: r.midX - w * k, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + h), control1: CGPoint(x: r.midX + w * k, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + h * (1 - k)))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        case .hexagon: polygon([(0.25, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0.25, 1), (0, 0.5)])
        case .diamond: polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
        }
        return p
    }

    /// White inside, black outside.
    func stencil(_ size: CGSize) -> CIImage? {
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(path(in: CGRect(origin: .zero, size: size)))
        ctx.fillPath()
        return ctx.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
    }
}

/// Ready-made crop proportions, longer side first.
public enum AspectPreset: String, CaseIterable, Identifiable {
    case original = "Original", free = "Free", square = "1:1", r5x4 = "5:4", r4x3 = "4:3", r7x5 = "7:5", r3x2 = "3:2",
         r16x9 = "16:9", r2x1 = "2:1", r21x9 = "21:9", r65x24 = "65:24"
    public var id: String { rawValue }
    /// Width over height when lying down; nil for the two that depend on the photo or the user.
    public var ratio: Double? {
        let n = rawValue.split(separator: ":").compactMap { Double($0) }
        return n.count == 2 ? n[0] / n[1] : nil
    }
    public var note: String {
        switch self {
        case .original: return "The photo’s own proportions"
        case .free: return "Any shape"
        case .square: return "Square"
        case .r5x4: return "Prints, Instagram portrait"
        case .r4x3: return "Tablets, small cameras"
        case .r7x5: return "Greeting cards"
        case .r3x2: return "Most cameras, 4×6 prints"
        case .r16x9: return "TV, YouTube, phone stories"
        case .r2x1: return "Wide"
        case .r21x9: return "Cinema"
        case .r65x24: return "Panorama"
        }
    }
}
