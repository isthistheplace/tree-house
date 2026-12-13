import Foundation

/// A white balance choice. Kelvin values mean different things for RAW files
/// (absolute) and for JPEG-like files (relative to 6500 K), so the photo's own
/// "as shot" reference is kept to translate between the two when pasting.
public struct WhiteBalance: Codable, Equatable {
    public var temperature: Double
    public var tint: Double
    public var referenceTemperature: Double
    public var referenceTint: Double
    public var fromRaw: Bool

    public init(temperature: Double, tint: Double, reference: PhotoSource.AsShot) {
        self.temperature = temperature
        self.tint = tint
        referenceTemperature = reference.temperature
        referenceTint = reference.tint
        fromRaw = reference.isRaw
    }

    /// The same look expressed for another photo.
    public func adapted(to target: PhotoSource.AsShot) -> WhiteBalance {
        if fromRaw == target.isRaw {
            return WhiteBalance(temperature: temperature, tint: tint, reference: target)
        }
        // Shift in mireds, which are roughly perceptually even.
        let shift = 1e6 / temperature - 1e6 / referenceTemperature
        let mired = max(1e6 / target.temperature + shift, 1e6 / 12000)
        return WhiteBalance(
            temperature: min(max(1e6 / mired, 2000), 12000),
            tint: min(max(target.tint + tint - referenceTint, -150), 150),
            reference: target)
    }
}

public struct CurvePoint: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct ToneCurves: Codable, Equatable {
    public static let identity = [CurvePoint(0, 0), CurvePoint(1, 1)]
    public var rgb = ToneCurves.identity
    public var red = ToneCurves.identity
    public var green = ToneCurves.identity
    public var blue = ToneCurves.identity
    public init() {}
    public var isIdentity: Bool { self == ToneCurves() }
}

public enum ColorBand: Int, CaseIterable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    public var name: String { String(describing: self).capitalized }
    /// Hue at the centre of the band, in degrees. Must match the GPU kernel.
    public var hue: Double { [0, 30, 60, 120, 180, 240, 275, 315][rawValue] }
}

public struct BandAdjustment: Codable, Equatable {
    public var hue = 0.0, saturation = 0.0, luminance = 0.0
    public init() {}
}

/// One color wheel: which color to add, how much, and how bright to make those tones.
public struct ColorWheel: Codable, Equatable {
    public var hue = 0.0 // degrees
    public var amount = 0.0 // 0...100
    public var luminance = 0.0
    public init(hue: Double = 0, amount: Double = 0, luminance: Double = 0) {
        self.hue = hue; self.amount = amount; self.luminance = luminance
    }
    public var isNeutral: Bool { amount == 0 && luminance == 0 }
}

/// Separate colors for the dark, middle and bright parts of a photo.
public struct ColorGrade: Codable, Equatable {
    public var shadows = ColorWheel(), midtones = ColorWheel(), highlights = ColorWheel()
    /// How far the three ranges reach into each other, 0...100.
    public var blending = 50.0
    /// Above 0 treats more of the photo as highlights, below 0 as shadows.
    public var balance = 0.0
    public init() {}
    public var isNeutral: Bool { shadows.isNeutral && midtones.isNeutral && highlights.isNeutral }
}

/// Crop rectangle in 0...1 units with a top-left origin, measured after
/// rotation and straightening.
public struct CropRect: Codable, Equatable {
    public var x = 0.0, y = 0.0, width = 1.0, height = 1.0
    public init() {}
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var isFull: Bool { self == CropRect() }
}

/// Bends and tilts applied to the whole frame. All -100...100.
public struct Distortion: Codable, Equatable {
    public var vertical = 0.0, horizontal = 0.0 // perspective
    public var stretch = 0.0
    public var bulge = 0.0
    public var swirl = 0.0
    public init() {}
}

/// Four corners that get pulled out into a rectangle, in 0...1 frame units with a top-left origin.
public struct CornerCrop: Codable, Equatable {
    public var topLeft = CurvePoint(0, 0), topRight = CurvePoint(1, 0)
    public var bottomRight = CurvePoint(1, 1), bottomLeft = CurvePoint(0, 1)
    public init() {}
    public init(_ c: CropRect) {
        topLeft = CurvePoint(c.x, c.y); topRight = CurvePoint(c.x + c.width, c.y)
        bottomRight = CurvePoint(c.x + c.width, c.y + c.height); bottomLeft = CurvePoint(c.x, c.y + c.height)
    }
    /// Clockwise from the top left.
    public var points: [CurvePoint] {
        get { [topLeft, topRight, bottomRight, bottomLeft] }
        set { topLeft = newValue[0]; topRight = newValue[1]; bottomRight = newValue[2]; bottomLeft = newValue[3] }
    }
    /// Corners must keep their order and not fold over, or there is no sensible picture to make.
    public var isValid: Bool {
        let p = points
        return (0..<4).allSatisfy { i in
            let a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) > 0.002
        }
    }
    /// The upright rectangle around the corners.
    public var bounds: CropRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CropRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

/// Parts of an edit that can be copied or saved independently.
public enum SettingsGroup: String, Codable, CaseIterable, Identifiable {
    case light, curves, whiteBalance, color, grading, effects, detail, masks, blurs, geometry
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .light: return "Light (exposure, contrast, highlights…)"
        case .curves: return "Tone curves"
        case .whiteBalance: return "White balance"
        case .color: return "Color (vibrance, saturation, color mixer)"
        case .grading: return "Color wheels"
        case .masks: return "Masks"
        case .blurs: return "Blurs"
        case .effects: return "Effects (clarity, vignette, grain)"
        case .detail: return "Detail (sharpening, noise reduction)"
        case .geometry: return "Crop, rotation and distortion"
        }
    }
    /// These are placed by hand on one photo, so they are left out unless asked for.
    public static let placed: Set<SettingsGroup> = [.masks, .blurs, .geometry]
    public static let defaults = Set(allCases).subtracting(placed)
}

/// Everything the user did to a photo. The original file is never changed.
/// Sliders run -100...100 or 0...100 unless noted.
public struct EditSettings: Equatable {
    // Light
    public var exposure = 0.0 // stops, -5...5
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    // Curves
    public var curves = ToneCurves()
    // White balance; nil means as shot
    public var whiteBalance: WhiteBalance?
    // Color
    public var vibrance = 0.0
    public var saturation = 0.0
    public var bands = Array(repeating: BandAdjustment(), count: ColorBand.allCases.count)
    public var grade = ColorGrade()
    // Effects
    public var clarity = 0.0
    public var vignette = 0.0
    public var grainAmount = 0.0
    public var grainSize = 25.0
    public var grainRoughness = 50.0
    // Detail
    public var sharpening = 0.0
    public var noiseReduction = 0.0
    // Placed on the photo; applied in order
    public var masks: [Mask] = []
    public var blurs: [Blur] = []
    // Geometry
    public var quarterTurns = 0 // clockwise
    public var flipped = false
    public var straighten = 0.0 // degrees clockwise, -45...45
    public var distortion = Distortion()
    public var crop = CropRect()
    /// Replaces `crop` when set.
    public var corners: CornerCrop?
    public var shape = CropShape.rectangle

    public init() {}

    /// Copies the chosen groups of `other` onto these settings.
    public func applying(_ other: EditSettings, groups: Set<SettingsGroup>,
                         for target: PhotoSource.AsShot?) -> EditSettings {
        var r = self
        if groups.contains(.light) {
            r.exposure = other.exposure; r.contrast = other.contrast
            r.highlights = other.highlights; r.shadows = other.shadows
            r.whites = other.whites; r.blacks = other.blacks
        }
        if groups.contains(.curves) { r.curves = other.curves }
        if groups.contains(.whiteBalance) {
            if let target { r.whiteBalance = other.whiteBalance?.adapted(to: target) }
            else { r.whiteBalance = other.whiteBalance }
        }
        if groups.contains(.color) {
            r.vibrance = other.vibrance; r.saturation = other.saturation; r.bands = other.bands
        }
        if groups.contains(.grading) { r.grade = other.grade }
        if groups.contains(.masks) { r.masks = other.masks }
        if groups.contains(.blurs) { r.blurs = other.blurs }
        if groups.contains(.effects) {
            r.clarity = other.clarity; r.vignette = other.vignette
            r.grainAmount = other.grainAmount; r.grainSize = other.grainSize
            r.grainRoughness = other.grainRoughness
        }
        if groups.contains(.detail) {
            r.sharpening = other.sharpening; r.noiseReduction = other.noiseReduction
        }
        if groups.contains(.geometry) {
            r.quarterTurns = other.quarterTurns; r.flipped = other.flipped
            r.straighten = other.straighten; r.crop = other.crop
            r.distortion = other.distortion; r.corners = other.corners; r.shape = other.shape
        }
        return r
    }

    /// Rotates what is on screen by 90 degrees, carrying the crop along.
    public mutating func rotate(clockwise: Bool) {
        // The turn is applied before the flip, so a flipped photo turns the other way.
        let step = clockwise != flipped ? 1 : 3
        quarterTurns = (quarterTurns + step) % 4
        let c = crop
        crop = clockwise
            ? CropRect(x: 1 - c.y - c.height, y: c.x, width: c.height, height: c.width)
            : CropRect(x: c.y, y: 1 - c.x - c.width, width: c.height, height: c.width)
        let d = distortion
        distortion.horizontal = clockwise ? -d.vertical : d.vertical
        distortion.vertical = clockwise ? d.horizontal : -d.horizontal
        distortion.stretch = -d.stretch
        if let k = corners?.points {
            let p = k.map { clockwise ? CurvePoint(1 - $0.y, $0.x) : CurvePoint($0.y, 1 - $0.x) }
            corners!.points = clockwise ? [p[3], p[0], p[1], p[2]] : [p[1], p[2], p[3], p[0]]
        }
    }

    public mutating func flip() {
        flipped.toggle()
        straighten = -straighten
        crop.x = 1 - crop.x - crop.width
        distortion.horizontal = -distortion.horizontal
        distortion.swirl = -distortion.swirl
        if let k = corners?.points {
            let p = k.map { CurvePoint(1 - $0.x, $0.y) }
            corners!.points = [p[1], p[0], p[3], p[2]]
        }
    }
}

extension EditSettings: Codable {
    enum CodingKeys: String, CodingKey {
        case exposure, contrast, highlights, shadows, whites, blacks, curves, whiteBalance
        case vibrance, saturation, bands, clarity, vignette, grainAmount, grainSize, grainRoughness
        case sharpening, noiseReduction, quarterTurns, flipped, straighten, crop
        case grade, masks, blurs, distortion, corners, shape
    }

    /// Missing values fall back to their defaults, so files saved by an older
    /// version keep working when new controls are added.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        try get(.exposure, &exposure); try get(.contrast, &contrast)
        try get(.highlights, &highlights); try get(.shadows, &shadows)
        try get(.whites, &whites); try get(.blacks, &blacks)
        try get(.curves, &curves)
        whiteBalance = try c.decodeIfPresent(WhiteBalance.self, forKey: .whiteBalance)
        try get(.vibrance, &vibrance); try get(.saturation, &saturation)
        try get(.bands, &bands)
        let count = ColorBand.allCases.count
        bands = Array((bands + Array(repeating: BandAdjustment(), count: count)).prefix(count))
        try get(.clarity, &clarity); try get(.vignette, &vignette)
        try get(.grainAmount, &grainAmount); try get(.grainSize, &grainSize)
        try get(.grainRoughness, &grainRoughness)
        try get(.sharpening, &sharpening); try get(.noiseReduction, &noiseReduction)
        try get(.quarterTurns, &quarterTurns); try get(.flipped, &flipped)
        try get(.straighten, &straighten); try get(.crop, &crop)
        try get(.grade, &grade); try get(.masks, &masks); try get(.blurs, &blurs)
        try get(.distortion, &distortion); try get(.shape, &shape)
        corners = try c.decodeIfPresent(CornerCrop.self, forKey: .corners)
    }
}
