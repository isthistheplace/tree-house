import CoreGraphics
import Foundation
import simd

/// Where each spot of the finished picture comes from in the original photo, and back.
/// Used both to draw the picture and to place masks and handles on it. Points are 0...1
/// from the top left. Must match `frameWarp` in Kernels.swift.
public struct GeometryMap {
    /// Upright size after quarter turns, in full-size pixels.
    let frame: CGSize
    /// Size of the picture this map describes, in full-size pixels.
    public let output: CGSize
    let quarterTurns: Int, flipped: Bool
    let rotation: SIMD2<Double> // cos, sin
    let scale: SIMD2<Double>
    let perspective: SIMD2<Double>
    let bulge: Double, swirl: Double, swirlRadius: Double
    /// Finished picture (0...1) to frame (0...1).
    let toFrame: simd_double3x3
    private let fromFrame: simd_double3x3
    private let half: SIMD2<Double>, unit: Double

    /// True when pixels have to be moved by more than turning, flipping and cropping.
    let needsWarp: Bool

    public init(full: CGSize, settings s: EditSettings, includeCrop: Bool = true) {
        quarterTurns = ((s.quarterTurns % 4) + 4) % 4
        flipped = s.flipped
        frame = quarterTurns % 2 == 0 ? full : CGSize(width: full.height, height: full.width)
        half = SIMD2(Double(frame.width), Double(frame.height)) / 2
        unit = simd_length(half)

        let a = s.straighten * .pi / 180, d = s.distortion
        rotation = SIMD2(cos(a), sin(a))
        perspective = SIMD2(d.horizontal, d.vertical) / 100 * 0.6
        bulge = d.bulge > 0 ? d.bulge / 100 * 0.8 : d.bulge / 100 * 0.24
        swirl = d.swirl / 100 * 2.5
        swirlRadius = min(half.x, half.y) / unit
        let stretch = exp(d.stretch / 100 * 0.5)

        if includeCrop, let k = s.corners {
            toFrame = Self.square(to: k.points)
            let f = frame
            func side(_ a: CurvePoint, _ b: CurvePoint) -> Double { hypot((a.x - b.x) * Double(f.width), (a.y - b.y) * Double(f.height)) }
            output = CGSize(width: max(((side(k.topLeft, k.topRight) + side(k.bottomLeft, k.bottomRight)) / 2).rounded(), 1),
                            height: max(((side(k.topLeft, k.bottomLeft) + side(k.topRight, k.bottomRight)) / 2).rounded(), 1))
        } else {
            let c = includeCrop ? s.crop : CropRect()
            toFrame = simd_double3x3(rows: [SIMD3(c.width, 0, c.x), SIMD3(0, c.height, c.y), SIMD3(0, 0, 1)])
            output = CGSize(width: max((frame.width * c.width).rounded(), 1), height: max((frame.height * c.height).rounded(), 1))
        }
        fromFrame = toFrame.inverse
        let bent = s.straighten != 0 || d != Distortion()
        needsWarp = bent || (includeCrop && s.corners != nil)

        // Zoom in just enough that no empty corners can appear.
        var fill = 1.0
        if bent {
            let (h, u, rot, p, b) = (half, unit, rotation, perspective, bulge)
            let edge = (0..<33).flatMap { i -> [SIMD2<Double>] in
                let t = Double(i) / 16 - 1
                return [SIMD2(t, -1), SIMD2(t, 1), SIMD2(-1, t), SIMD2(1, t)].map { $0 * h / u }
            }
            func fits(_ z: Double) -> Bool {
                edge.allSatisfy {
                    let q = Self.bend($0, rotation: rot, scale: SIMD2(1 / stretch, stretch) / z, perspective: p, bulge: b)
                    return abs(q.x) <= h.x / u + 1e-9 && abs(q.y) <= h.y / u + 1e-9
                }
            }
            if !fits(1) {
                var lo = 1.0, hi = 12.0
                for _ in 0..<26 { let m = (lo + hi) / 2; if fits(m) { hi = m } else { lo = m } }
                fill = hi
            }
        }
        scale = SIMD2(1 / stretch, stretch) / fill
    }

    /// Everything but the swirl, which never reaches the edge of the frame.
    private static func bend(_ p0: SIMD2<Double>, rotation r: SIMD2<Double>, scale: SIMD2<Double>,
                             perspective: SIMD2<Double>, bulge k: Double) -> SIMD2<Double> {
        var p = SIMD2(p0.x * r.x + p0.y * r.y, p0.y * r.x - p0.x * r.y) * scale
        p /= max(1 + simd_dot(p, perspective), 0.05)
        return p * (1 + k * simd_length_squared(p)) / (1 + k)
    }

    private func spin(_ p: SIMD2<Double>, _ direction: Double) -> SIMD2<Double> {
        let r = simd_length(p) / swirlRadius
        guard swirl != 0, r < 1 else { return p }
        let f = 1 - r * r, a = direction * swirl * f * f
        return SIMD2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a))
    }

    private static func apply(_ m: simd_double3x3, _ p: SIMD2<Double>) -> SIMD2<Double> {
        let q = m * SIMD3(p.x, p.y, 1)
        return SIMD2(q.x, q.y) / (abs(q.z) < 1e-9 ? 1e-9 : q.z)
    }

    /// The map from the unit square to four corners, clockwise from the top left.
    private static func square(to c: [CurvePoint]) -> simd_double3x3 {
        let dx1 = c[1].x - c[2].x, dx2 = c[3].x - c[2].x, dx3 = c[0].x - c[1].x + c[2].x - c[3].x
        let dy1 = c[1].y - c[2].y, dy2 = c[3].y - c[2].y, dy3 = c[0].y - c[1].y + c[2].y - c[3].y
        let det = dx1 * dy2 - dx2 * dy1, safe = abs(det) < 1e-9 ? 1e-9 : det
        let g = (dx3 * dy2 - dx2 * dy3) / safe, h = (dx1 * dy3 - dx3 * dy1) / safe
        return simd_double3x3(rows: [
            SIMD3(c[1].x - c[0].x + g * c[1].x, c[3].x - c[0].x + h * c[3].x, c[0].x),
            SIMD3(c[1].y - c[0].y + g * c[1].y, c[3].y - c[0].y + h * c[3].y, c[0].y),
            SIMD3(g, h, 1)])
    }

    /// Finished picture to the turned and flipped, but not yet bent, frame.
    func source(_ out: SIMD2<Double>) -> SIMD2<Double> {
        let p = (Self.apply(toFrame, out) * 2 - 1) * half / unit
        let q = spin(Self.bend(p, rotation: rotation, scale: scale, perspective: perspective, bulge: bulge), 1)
        return (q * unit / half + 1) / 2
    }

    /// The spot in the original photo shown at this spot of the finished picture.
    public func photo(from out: CGPoint) -> CGPoint {
        var p = source(SIMD2(Double(out.x), Double(out.y)))
        if flipped { p.x = 1 - p.x }
        switch quarterTurns {
        case 1: p = SIMD2(p.y, 1 - p.x)
        case 2: p = SIMD2(1 - p.x, 1 - p.y)
        case 3: p = SIMD2(1 - p.y, p.x)
        default: break
        }
        return CGPoint(x: p.x, y: p.y)
    }

    /// Where a spot of the original photo ends up in the finished picture.
    public func output(from photo: CGPoint) -> CGPoint {
        var p = SIMD2(Double(photo.x), Double(photo.y))
        switch quarterTurns {
        case 1: p = SIMD2(1 - p.y, p.x)
        case 2: p = SIMD2(1 - p.x, 1 - p.y)
        case 3: p = SIMD2(p.y, 1 - p.x)
        default: break
        }
        if flipped { p.x = 1 - p.x }
        p = spin((p * 2 - 1) * half / unit, -1)
        // Undo the bulge: solve r (1 + k r²) / (1 + k) = length.
        let length = simd_length(p)
        if bulge != 0, length > 1e-9 {
            var r = length
            for _ in 0..<12 {
                let slope = max((1 + 3 * bulge * r * r) / (1 + bulge), 0.05)
                r -= (r * (1 + bulge * r * r) / (1 + bulge) - length) / slope
                r = min(max(r, 0), 3)
            }
            p *= r / length
        }
        p /= max(1 - simd_dot(p, perspective), 0.05)
        p /= scale
        p = SIMD2(p.x * rotation.x - p.y * rotation.y, p.x * rotation.y + p.y * rotation.x)
        p = Self.apply(fromFrame, (p * unit / half + 1) / 2)
        return CGPoint(x: p.x, y: p.y)
    }
}
