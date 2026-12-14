import PhotoCore
import SwiftUI

/// The placed shape of the selected mask or blur, with the handles that move it.
/// All math happens on the original photo, so handles stay right on turned and bent photos.
@MainActor
struct AreaShape {
    enum Style { case ellipse, gradient, band, spot }
    enum Handle: Equatable { case centre, turn, side(CGFloat, CGFloat) }

    let model: EditorModel
    let area: Area
    let style: Style

    static func current(_ m: EditorModel) -> AreaShape? {
        guard m.source != nil else { return nil }
        if m.tool == .mask, let k = m.currentMask, k.isOn {
            if k.kind == .radial { return AreaShape(model: m, area: k.area, style: .ellipse) }
            if k.kind == .linear { return AreaShape(model: m, area: k.area, style: .gradient) }
        }
        if m.tool == .blur, let b = m.currentBlur, b.isOn {
            switch b.kind {
            case .radial: return AreaShape(model: m, area: b.area, style: .ellipse)
            case .tiltShift: return AreaShape(model: m, area: b.area, style: .band)
            case .spin, .zoom: return AreaShape(model: m, area: b.area, style: .spot)
            default: return nil
            }
        }
        return nil
    }

    private var full: CGSize { model.source?.fullSize ?? CGSize(width: 1, height: 1) }
    private var long: CGFloat { max(full.width, full.height) }

    /// A point of the shape, in its own directions and units of the longer side, on the canvas.
    func spot(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        let o = Self.turned(CGPoint(x: u, y: v), area.angle)
        let x: CGFloat = CGFloat(area.x) + o.x * long / full.width, y: CGFloat = CGFloat(area.y) + o.y * long / full.height
        return model.toCanvas(CGPoint(x: x, y: y))
    }
    private static func turned(_ p: CGPoint, _ degrees: Double) -> CGPoint {
        let t: CGFloat = CGFloat(degrees) * .pi / 180, c: CGFloat = CoreGraphics.cos(t), s: CGFloat = CoreGraphics.sin(t)
        return CGPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
    }
    /// A canvas point relative to the centre, in units of the longer side.
    private func offset(_ p: CGPoint, _ a: Area) -> CGPoint {
        let q = model.toPhoto(p)
        let dx: CGFloat = q.x - CGFloat(a.x), dy: CGFloat = q.y - CGFloat(a.y)
        return CGPoint(x: dx * full.width / long, y: dy * full.height / long)
    }

    /// Canvas points per unit of the longer side.
    private var pointsPerUnit: CGFloat { max(long * model.viewport.scale / model.viewport.pixelScale, 1) }

    var handles: [(Handle, CGPoint)] {
        let rx = CGFloat(area.radiusX), ry = CGFloat(area.radiusY), gap: CGFloat = (Platform.isTouch ? 44 : 30) / pointsPerUnit
        var h: [(Handle, CGPoint)] = [(.centre, spot(0, 0))]
        switch style {
        case .spot: break
        case .ellipse: h += [(.side(1, 0), spot(rx, 0)), (.side(-1, 0), spot(-rx, 0)), (.side(0, 1), spot(0, ry)), (.side(0, -1), spot(0, -ry)), (.turn, spot(0, -ry - gap))]
        case .gradient, .band: h += [(.side(0, 1), spot(0, ry)), (.side(0, -1), spot(0, -ry)), (.turn, spot(90 / pointsPerUnit, 0))]
        }
        return h
    }

    func handle(near p: CGPoint) -> Handle? {
        let near = handles.map { ($0.0, hypot($0.1.x - p.x, $0.1.y - p.y)) }.min { $0.1 < $1.1 }
        if let near, near.1 < 14 * Platform.reach { return near.0 }
        if style == .gradient || style == .band { // the lines can be dragged anywhere along their length
            let v = Self.turned(offset(p, area), -area.angle).y, reach: CGFloat = 7 * Platform.reach / pointsPerUnit
            if abs(v) < reach { return .centre }
            if abs(abs(v) - CGFloat(area.radiusY)) < reach { return .side(0, v > 0 ? 1 : -1) }
        }
        return nil
    }

    func moved(_ h: Handle, from start: Area, grabbed: CGPoint, to p: CGPoint, even: Bool) -> Area {
        var a = start
        let now = offset(p, start), was = offset(grabbed, start)
        switch h {
        case .centre:
            let dx = Double((now.x - was.x) * long / full.width), dy = Double((now.y - was.y) * long / full.height)
            a.x = min(max(start.x + dx, -0.2), 1.2)
            a.y = min(max(start.y + dy, -0.2), 1.2)
        case .turn:
            let to = Double(CoreGraphics.atan2(now.y, now.x)), from = Double(CoreGraphics.atan2(was.y, was.x))
            var turn: Double = (to - from) * 180 / Double.pi
            if even { turn = ((start.angle + turn) / 15).rounded() * 15 - start.angle }
            a.angle = ((start.angle + turn + 540).truncatingRemainder(dividingBy: 360) - 180)
        case .side(let x, let y):
            func along(_ o: CGPoint) -> Double { let p = Self.turned(o, -start.angle); return Double(x != 0 ? p.x * x : p.y * y) }
            let from = x != 0 ? start.radiusX : start.radiusY
            let next: Double = min(max(from + along(now) - along(was), 0.005), 2)
            if x != 0 { a.radiusX = next } else { a.radiusY = next }
            if even, style == .ellipse { let k = next / from; a.radiusX = start.radiusX * k; a.radiusY = start.radiusY * k }
        }
        return a
    }

    func outline(_ scale: CGFloat = 1) -> Path {
        Path { p in
            let rx = CGFloat(area.radiusX) * scale, ry = CGFloat(area.radiusY) * scale
            p.addLines((0...72).map { i -> CGPoint in
                let t: CGFloat = CGFloat(i) / 72 * 2 * .pi
                return spot(CoreGraphics.cos(t) * rx, CoreGraphics.sin(t) * ry)
            })
            p.closeSubpath()
        }
    }
    func line(_ v: CGFloat) -> Path { Path { p in p.addLines((-24...24).map { spot(CGFloat($0) / 16, v) }) } }
}

struct AreaOverlay: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport

    var body: some View {
        if let s = AreaShape.current(model) {
            let soft = CGFloat(1 - s.area.feather / 100)
            Canvas { ctx, _ in
                func draw(_ p: Path, dashed: Bool = false) {
                    let dash: [CGFloat] = dashed ? [5, 4] : []
                    ctx.stroke(p, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 2.5, dash: dash))
                    ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.25, dash: dash))
                }
                switch s.style {
                case .ellipse:
                    draw(s.outline())
                    if soft > 0.05, soft < 0.97 { draw(s.outline(soft), dashed: true) }
                    draw(Path { $0.move(to: s.spot(0, -s.area.radiusY)); $0.addLine(to: s.handles.last!.1) })
                case .gradient, .band:
                    draw(s.line(-s.area.radiusY)); draw(s.line(s.area.radiusY))
                    draw(s.line(0), dashed: true)
                case .spot: break
                }
                for (h, p) in s.handles {
                    let r: CGFloat = (h == .centre ? 6.5 : 5) * (Platform.isTouch ? 1.4 : 1)
                    let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                    ctx.fill(dot, with: .color(h == .centre ? Theme.fill : .white))
                    ctx.stroke(dot, with: .color(h == .centre ? .white : Theme.fill), lineWidth: 1.5)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Shows how large the brush is.
struct BrushRing: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport
    @ObservedObject var pointer: Pointer

    var body: some View {
        if let p = pointer.at, let full = model.source?.fullSize {
            let r: CGFloat = max(CGFloat(model.brush.radius) * max(full.width, full.height) * viewport.scale / viewport.pixelScale, 1.5)
            ZStack {
                Circle().stroke(.black.opacity(0.4), lineWidth: 2.5)
                Circle().stroke(.white, lineWidth: 1.25)
                Circle().stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).padding(r * model.brush.softness / 100 * 0.98)
                Image(systemName: model.brush.erase ? "minus" : "plus").font(Theme.font(9, .bold)).foregroundStyle(.white).shadow(radius: 1)
            }
            .frame(width: 2 * r, height: 2 * r).position(p)
            .allowsHitTesting(false)
        }
    }
}
