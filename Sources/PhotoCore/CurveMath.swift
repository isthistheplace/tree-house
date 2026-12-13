import Foundation

/// Smooth curve through control points that never overshoots between them
/// (monotone cubic interpolation, Fritsch-Carlson).
public struct CurveMath {
    let xs: [Double], ys: [Double], slopes: [Double]

    public init(_ points: [CurvePoint]) {
        var p = points.sorted { $0.x < $1.x }
        if p.isEmpty { p = ToneCurves.identity }
        let xs = p.map(\.x), ys = p.map(\.y), n = p.count
        var slopes = [Double](repeating: 0, count: n)
        if n > 1 {
            var d = [Double](repeating: 0, count: n - 1)
            for i in 0..<n - 1 {
                let rise: Double = ys[i + 1] - ys[i]
                d[i] = rise / max(xs[i + 1] - xs[i], 1e-6)
            }
            slopes[0] = d[0]; slopes[n - 1] = d[n - 2]
            for i in 1..<max(n - 1, 1) { slopes[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
            for i in 0..<n - 1 {
                if d[i] == 0 { slopes[i] = 0; slopes[i + 1] = 0; continue }
                let a = slopes[i] / d[i], b = slopes[i + 1] / d[i], h = a * a + b * b
                if h > 9 {
                    let t = 3 / h.squareRoot()
                    slopes[i] = t * a * d[i]; slopes[i + 1] = t * b * d[i]
                }
            }
        }
        self.xs = xs; self.ys = ys; self.slopes = slopes
    }

    public func value(at x: Double) -> Double {
        guard let first = xs.first, let last = xs.last else { return x }
        if x <= first { return ys[0] }
        if x >= last { return ys[ys.count - 1] }
        let i = (xs.firstIndex { $0 > x } ?? xs.count - 1) - 1
        let h = max(xs[i + 1] - xs[i], 1e-6), t = (x - xs[i]) / h, t2 = t * t, t3 = t2 * t
        let y = (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * slopes[i]
            + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h * slopes[i + 1]
        return min(max(y, 0), 1)
    }

    /// RGB float triples: each channel's own curve, then the combined one.
    static func table(_ curves: ToneCurves, count: Int = 1024) -> Data {
        let all = CurveMath(curves.rgb)
        let channels = [curves.red, curves.green, curves.blue].map(CurveMath.init)
        var out = [Float](); out.reserveCapacity(count * 3)
        for i in 0..<count {
            let x = Double(i) / Double(count - 1)
            for c in channels { out.append(Float(all.value(at: c.value(at: x)))) }
        }
        return out.withUnsafeBytes { Data($0) }
    }
}
