import Foundation

/// A placed shape: an ellipse, or a band when used for gradients and tilt-shift.
/// The centre is 0...1 of the unedited photo from its top left, so it stays on its subject
/// when the photo is cropped or turned. Sizes are fractions of the photo's longer side.
public struct Area: Codable, Equatable {
    public var x = 0.5, y = 0.5
    public var radiusX = 0.25
    /// For bands: distance from the middle line to the edge.
    public var radiusY = 0.25
    public var angle = 0.0 // degrees clockwise
    public var feather = 50.0 // 0...100
    public init() {}
    public init(x: Double, y: Double, radiusX: Double, radiusY: Double, angle: Double = 0, feather: Double = 50) {
        self.x = x; self.y = y; self.radiusX = radiusX; self.radiusY = radiusY; self.angle = angle; self.feather = feather
    }
}

/// One movement of the brush. Points are x, y pairs in 0...1 photo units.
public struct BrushStroke: Codable, Equatable {
    public var points: [Double]
    public var radius: Double // fraction of the longer side
    public var softness: Double // 0...100
    public var erase: Bool
    public init(points: [Double], radius: Double, softness: Double, erase: Bool) {
        self.points = points; self.radius = radius; self.softness = softness; self.erase = erase
    }
}

/// Changes made only inside a mask. Sliders run -100...100 unless noted.
public struct LocalAdjustments: Codable, Equatable {
    public var exposure = 0.0 // stops, -4...4
    public var contrast = 0.0, highlights = 0.0, shadows = 0.0
    public var temperature = 0.0, tint = 0.0, saturation = 0.0
    public var clarity = 0.0
    public var blur = 0.0 // 0...100
    public init() {}
}

/// A part of the photo with its own adjustments.
public struct Mask: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Identifiable {
        case subject, brush, linear, radial, brightness, color
        public var id: String { rawValue }
        public var name: String {
            switch self {
            case .subject: return "Subject"
            case .brush: return "Brush"
            case .linear: return "Linear gradient"
            case .radial: return "Radial gradient"
            case .brightness: return "Brightness range"
            case .color: return "Color range"
            }
        }
    }
    public var id = UUID()
    public var kind: Kind
    public var isOn = true
    public var inverted = false
    public var area = Area()
    /// Brightness range, 0...100.
    public var low = 60.0, high = 100.0
    /// Color range: the picked color (gamma-encoded Display P3) and how similar others must be.
    public var color: [Double]?
    public var tolerance = 35.0
    /// Painted on top of the shape above.
    public var strokes: [BrushStroke] = []
    public var adjust = LocalAdjustments()
    public init(_ kind: Kind) { self.kind = kind }
}

public struct Blur: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Identifiable {
        case radial, tiltShift, background, motion, spin, zoom, soft
        public var id: String { rawValue }
        public var name: String {
            switch self {
            case .radial: return "Radial"
            case .tiltShift: return "Tilt-shift"
            case .background: return "Background"
            case .motion: return "Motion"
            case .spin: return "Spin"
            case .zoom: return "Zoom"
            case .soft: return "Whole photo"
            }
        }
    }
    public var id = UUID()
    public var kind: Kind
    public var isOn = true
    public var amount = 40.0 // 0...100
    public var area = Area()
    public init(_ kind: Kind) {
        self.kind = kind
        if kind == .tiltShift { area.radiusY = 0.12 }
    }
}
