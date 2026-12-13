import Foundation

/// Crop dragging, kept free of UI code so it can be tested.
/// `ratio` is the locked width / height in 0...1 units, or nil for free cropping.
public enum CropMath {
    static let minimum = 0.03

    /// `hx` and `hy` say which edges are dragged: -1 left/top, 1 right/bottom, 0 neither. Both 0 moves the crop.
    public static func drag(_ c: CropRect, hx: Int, hy: Int, dx: Double, dy: Double, ratio: Double?) -> CropRect {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), max(lo, hi)) }
        if hx == 0 && hy == 0 {
            return CropRect(x: clamp(c.x + dx, 0, 1 - c.width), y: clamp(c.y + dy, 0, 1 - c.height), width: c.width, height: c.height)
        }
        let right = c.x + c.width, bottom = c.y + c.height
        // Room available from the fixed side (or around the centre for the side that is not dragged).
        let roomW = hx > 0 ? 1 - c.x : hx < 0 ? right : 2 * min(c.x + c.width / 2, 1 - c.x - c.width / 2)
        let roomH = hy > 0 ? 1 - c.y : hy < 0 ? bottom : 2 * min(c.y + c.height / 2, 1 - c.y - c.height / 2)
        var w = c.width + Double(hx) * dx, h = c.height + Double(hy) * dy
        if let r = ratio {
            if hx == 0 { w = h * r } else if hy != 0 { w = max(w, h * r) }
            w = clamp(w, max(minimum, minimum * r), min(roomW, roomH * r))
            h = w / r
        } else {
            w = hx == 0 ? c.width : clamp(w, minimum, roomW)
            h = hy == 0 ? c.height : clamp(h, minimum, roomH)
        }
        let x = hx > 0 ? c.x : hx < 0 ? right - w : c.x + (c.width - w) / 2
        let y = hy > 0 ? c.y : hy < 0 ? bottom - h : c.y + (c.height - h) / 2
        return CropRect(x: max(x, 0), y: max(y, 0), width: w, height: h)
    }

    /// The largest crop with this shape, kept as close as possible to the current centre.
    public static func fit(_ c: CropRect, ratio r: Double) -> CropRect {
        let w = min(1, r), h = w / r
        return CropRect(x: min(max(c.x + c.width / 2 - w / 2, 0), 1 - w),
                        y: min(max(c.y + c.height / 2 - h / 2, 0), 1 - h), width: w, height: h)
    }

    /// Moves one corner, leaving it in place if the four would fold over.
    public static func drag(_ c: CornerCrop, corner: Int, dx: Double, dy: Double) -> CornerCrop {
        var out = c
        let p = c.points[corner]
        for k in [1.0, 0.75, 0.5, 0.25, 0.1] {
            out.points[corner] = CurvePoint(min(max(p.x + dx * k, 0), 1), min(max(p.y + dy * k, 0), 1))
            if out.isValid { return out }
        }
        return c
    }
}
