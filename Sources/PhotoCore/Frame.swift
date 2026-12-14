import CoreImage
import CoreText
import Foundation
#if os(macOS)
import AppKit
public typealias PlatformFont = NSFont
private typealias FontDescriptor = NSFontDescriptor
private let boldTrait = NSFontDescriptor.SymbolicTraits.bold, italicTrait = NSFontDescriptor.SymbolicTraits.italic
#else
import UIKit
public typealias PlatformFont = UIFont
private typealias FontDescriptor = UIFontDescriptor
private let boldTrait = UIFontDescriptor.SymbolicTraits.traitBold, italicTrait = UIFontDescriptor.SymbolicTraits.traitItalic
#endif

/// What is added to the finished photo on export: a frame, a watermark, the camera settings.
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

    /// Typeface of everything written on the export.
    public struct Face: Codable, Equatable {
        /// Nil is SF Pro, the system's own typeface.
        public var family: String?
        public var bold = false
        public var italic = false
        public init() {}

        public func font(_ size: CGFloat) -> PlatformFont {
            let system = PlatformFont.systemFont(ofSize: size)
            var d = system.fontDescriptor
            if family == Self.newYork { d = d.withDesign(.serif) ?? d }
            else if let family { d = FontDescriptor(fontAttributes: [.family: family]) }
            var traits: FontDescriptor.SymbolicTraits = []
            if bold { traits.insert(boldTrait) }
            if italic { traits.insert(italicTrait) }
            // Not every typeface has a bold or italic version; then the plain one is used.
            #if os(macOS)
            return (traits.isEmpty ? nil : NSFont(descriptor: d.withSymbolicTraits(traits), size: size)) ?? NSFont(descriptor: d, size: size) ?? system
            #else
            return UIFont(descriptor: (traits.isEmpty ? nil : d.withSymbolicTraits(traits)) ?? d, size: size)
            #endif
        }
        public static let newYork = "New York"
    }
    public var face = Face()

    public enum Place: String, Codable, CaseIterable, Identifiable {
        case topLeft = "Top left", topRight = "Top right", center = "Center", bottomLeft = "Bottom left", bottom = "Bottom", bottomRight = "Bottom right"
        public var id: String { rawValue }
    }
    public struct Watermark: Codable, Equatable {
        public var isOn = false
        public var text = ""
        public var place = Place.bottomRight
        public var size = 4.0 // percent of the photo's shorter side
        public var opacity = 70.0
        public init() {}
    }
    public struct Details: Codable, Equatable {
        public var isOn = false
        public var exposure = true // focal length, aperture, shutter speed, ISO
        public var camera = false, lens = false, date = false
        /// Used when there is no frame to write them on.
        public var place = Place.bottomLeft
        public var size = 3.2
        public init() {}
    }
    public var watermark = Watermark()
    public var details = Details()
    /// Text on the photo itself is white, or black for bright photos.
    public var darkText = false

    public init() {}

    enum CodingKeys: String, CodingKey { case style, paper, width, caption, face, watermark, details, darkText }
    /// Missing values keep their defaults, so choices saved by an older version still open.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? style
        paper = try c.decodeIfPresent(Paper.self, forKey: .paper) ?? paper
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? width
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? caption
        face = try c.decodeIfPresent(Face.self, forKey: .face) ?? face
        watermark = try c.decodeIfPresent(Watermark.self, forKey: .watermark) ?? watermark
        details = try c.decodeIfPresent(Details.self, forKey: .details) ?? details
        darkText = try c.decodeIfPresent(Bool.self, forKey: .darkText) ?? darkText
    }

    private var captionText: String { style == .polaroid ? caption.trimmingCharacters(in: .whitespacesAndNewlines) : "" }

    /// Size of the framed photo and where the photo sits in it (bottom-left origin).
    /// The lower edge grows if needed, so the camera settings fit on it.
    public func layout(photo: CGSize, shot: ShotDetails = ShotDetails()) -> (outer: CGSize, photo: CGRect) {
        guard style != .none else { return (photo, CGRect(origin: .zero, size: photo)) }
        let short = min(photo.width, photo.height), side = (short * width / 100).rounded()
        var bottom = style == .polaroid ? (side * 3.8).rounded() : side
        let lines = details.isOn ? shot.lines(details).count : 0
        if lines > 0 {
            let text = short * details.size / 100 * (CGFloat(lines) * 1.45 + 1.6)
            bottom = max(bottom, (captionText.isEmpty ? text : text + short * 0.06).rounded())
        }
        return (CGSize(width: photo.width + 2 * side, height: photo.height + side + bottom),
                CGRect(x: side, y: bottom, width: photo.width, height: photo.height))
    }

    /// `image` must start at the origin.
    func apply(to image: CIImage, shot: ShotDetails = ShotDetails()) -> CIImage {
        let (outer, spot) = layout(photo: image.extent.size, shot: shot), all = CGRect(origin: .zero, size: outer)
        let short = min(spot.width, spot.height)
        var out = image
        if style != .none {
            let c = paper.rgb
            let sheet = CIImage(color: CIColor(red: c.0, green: c.1, blue: c.2, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: all)
            out = image.transformed(by: CGAffineTransform(translationX: spot.minX, y: spot.minY)).composited(over: sheet)
        }
        func put(_ line: (image: CIImage, size: CGSize), _ x: CGFloat, _ y: CGFloat) {
            out = line.image.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())).composited(over: out)
        }
        let facts = details.isOn ? shot.lines(details) : [], factSize = short * details.size / 100

        // On the frame: the caption, then the camera settings below it.
        if style != .none {
            let ink: CGFloat = paper == .black ? 0.92 : 0.2
            let block = facts.compactMap { draw($0, factSize, ink: ink, alpha: 0.85, room: spot.width * 0.96) }
            let blockHeight = block.reduce(0) { $0 + $1.size.height * 1.15 }
            var room = CGRect(x: spot.minX, y: 0, width: spot.width, height: spot.minY)
            if !captionText.isEmpty {
                if !block.isEmpty { room.origin.y = blockHeight + factSize * 0.6; room.size.height -= room.origin.y }
                if let t = draw(captionText, room.height * (block.isEmpty ? 0.3 : 0.5), ink: ink, alpha: 1, room: room.width * 0.94) {
                    put(t, room.midX - t.size.width / 2, room.midY - t.size.height / 2)
                }
                room = CGRect(x: spot.minX, y: 0, width: spot.width, height: blockHeight + factSize * 1.2)
            }
            var y = room.midY + blockHeight / 2
            for t in block { y -= t.size.height * 1.15; put(t, spot.midX - t.size.width / 2, y + t.size.height * 0.075) }
        }

        // On the photo. Things sent to the same place are stacked.
        var written: [(Place, (image: CIImage, size: CGSize))] = []
        let ink: CGFloat = darkText ? 0.05 : 1, room = spot.width * 0.92
        let mark = watermark.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if watermark.isOn, !mark.isEmpty, let t = draw(mark, short * watermark.size / 100, ink: ink, alpha: watermark.opacity / 100, room: room, shadow: true) { written.append((watermark.place, t)) }
        if style == .none { written += facts.compactMap { f in draw(f, factSize, ink: ink, alpha: 0.92, room: room, shadow: true).map { (details.place, $0) } } }
        let gap = short * 0.035
        for place in Place.allCases {
            let items = written.filter { $0.0 == place }.map(\.1), height = items.reduce(0) { $0 + $1.size.height * 1.15 }
            var y: CGFloat
            switch place {
            case .topLeft, .topRight: y = spot.maxY - gap
            case .center: y = spot.midY + height / 2
            case .bottomLeft, .bottom, .bottomRight: y = spot.minY + gap + height
            }
            for t in items {
                y -= t.size.height * 1.15
                let x: CGFloat
                switch place {
                case .topLeft, .bottomLeft: x = spot.minX + gap
                case .topRight, .bottomRight: x = spot.maxX - gap - t.size.width
                case .center, .bottom: x = spot.midX - t.size.width / 2
                }
                put(t, x, y)
            }
        }
        return out.cropped(to: all)
    }

    /// One line of text, made smaller if it is wider than `room`. Its picture starts at the origin.
    private func draw(_ text: String, _ points: CGFloat, ink: CGFloat, alpha: CGFloat, room: CGFloat, shadow: Bool = false) -> (image: CIImage, size: CGSize)? {
        func line(_ points: CGFloat) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: face.font(points), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: ink, green: ink, blue: ink, alpha: 1)]))
        }
        var points = points
        let natural = CTLineGetTypographicBounds(line(points), nil, nil, nil)
        if natural > room { points *= room / natural }
        guard points > 0.5 else { return nil }
        let l = line(points)
        var up: CGFloat = 0, down: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(l, &up, &down, nil)), size = CGSize(width: width, height: up + down)
        // Script typefaces reach well outside their line, so leave room around it.
        let pad = (points * 0.8).rounded(.up)
        guard let ctx = CGContext(data: nil, width: Int(width + 2 * pad) + 1, height: Int(size.height + 2 * pad) + 1, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setAlpha(min(max(alpha, 0), 1))
        if shadow { ctx.setShadow(offset: .zero, blur: points * 0.22, color: CGColor(gray: ink > 0.5 ? 0 : 1, alpha: 0.45)) }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil) // letters and shadow fade together
        ctx.textPosition = CGPoint(x: pad, y: pad + down)
        CTLineDraw(l, ctx)
        ctx.endTransparencyLayer()
        return ctx.makeImage().map { (CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: -pad, y: -pad)), size) }
    }
}
