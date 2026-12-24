import PhotoCore
import SwiftUI

/// Where the pointer is over the photo. Separate, so moving the mouse redraws only what follows it.
@MainActor final class Pointer: ObservableObject { @Published var at: CGPoint? }

/// The rendered photo, drawn at its place in the viewport.
struct PhotoLayer: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport

    var body: some View {
        let r = viewport.photoRect, s = viewport.pixelScale
        return ZStack(alignment: .topLeading) {
            if let v = model.rendered {
                // A small version of the whole photo lies below, so zooming out never shows gaps.
                if let o = v.overview {
                    Image(decorative: o, scale: 1).resizable().interpolation(.high)
                        .frame(width: max(r.width, 1), height: max(r.height, 1)).offset(x: snap(r.minX), y: snap(r.minY))
                        .opacity(viewport.zoom == .fit && min(v.region.width, v.region.height) > 0.999 ? 0 : 1)
                }
                let w = v.region.width * r.width, h = v.region.height * r.height
                // Match pixels one to one whenever possible: resampling would undo the dithering.
                let native = CGSize(width: CGFloat(v.image.width) / s, height: CGFloat(v.image.height) / s)
                let exact = abs(native.width - w) < 2 && abs(native.height - h) < 2
                Image(decorative: v.image, scale: 1)
                    .resizable()
                    .interpolation(exact || viewport.scale >= 2 ? .none : .high)
                    .frame(width: max(exact ? native.width : w, 1), height: max(exact ? native.height : h, 1))
                    .offset(x: snap(r.minX + v.region.minX * r.width), y: snap(r.minY + v.region.minY * r.height))
            }
        }
        .allowsHitTesting(false)
    }

    private func snap(_ v: CGFloat) -> CGFloat { (v * viewport.pixelScale).rounded() / viewport.pixelScale }
}

struct Pill: ViewModifier {
    func body(content: Content) -> some View {
        content.font(Theme.font(12.5)).padding(.horizontal, 16).padding(.vertical, 9)
            .background(Theme.background, in: Capsule())
            .overlay { Capsule().strokeBorder(Theme.line) }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}

/// Draggable crop frame. Drag an edge or corner to resize, or the middle to move.
struct CropOverlay: View {
    @EnvironmentObject var model: EditorModel
    let frame: CGRect
    let showsThirds: Bool
    @State private var start: CropRect?
    /// How wide the parts are that can be grabbed.
    private let grip: CGFloat = Platform.isTouch ? 44 : 24

    var body: some View {
        let c = model.settings.crop
        let box = CGRect(x: frame.minX + c.x * frame.width, y: frame.minY + c.y * frame.height,
                         width: c.width * frame.width, height: c.height * frame.height)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(frame.insetBy(dx: -1, dy: -1)); p.addPath(Path(model.settings.shape.path(in: box))) }
                .fill(Theme.canvas.opacity(0.74), style: FillStyle(eoFill: true))
            if showsThirds {
                Path { p in
                    for i in 1...2 {
                        let x = box.minX + box.width * CGFloat(i) / 3, y = box.minY + box.height * CGFloat(i) / 3
                        p.move(to: CGPoint(x: x, y: box.minY)); p.addLine(to: CGPoint(x: x, y: box.maxY))
                        p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y))
                    }
                }
                .stroke(.white.opacity(0.55), lineWidth: 0.75)
            }
            Path(box).stroke(Theme.accent, lineWidth: 1.5)
            area(box.insetBy(dx: 8, dy: 8), 0, 0)
            handles(box)
        }
    }

    private func handles(_ box: CGRect) -> some View {
        ForEach(0..<9) { i in
            let hx = i % 3 - 1, hy = i / 3 - 1
            if hx != 0 || hy != 0 {
                let x = box.midX + CGFloat(hx) * box.width / 2, y = box.midY + CGFloat(hy) * box.height / 2
                let w = hx == 0 ? max(box.width - grip, 12) : grip, h = hy == 0 ? max(box.height - grip, 12) : grip
                if hx != 0 && hy != 0 { HandleDot().position(x: x, y: y) }
                area(CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), hx, hy)
            }
        }
    }

    private func area(_ r: CGRect, _ hx: Int, _ hy: Int) -> some View {
        Color.clear.contentShape(Rectangle())
            .frame(width: max(r.width, 1), height: max(r.height, 1))
            .offset(x: r.minX, y: r.minY)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    if start == nil { start = model.settings.crop }
                    model.settings.crop = CropMath.drag(
                        start!, hx: hx, hy: hy, dx: g.translation.width / frame.width, dy: g.translation.height / frame.height,
                        ratio: model.cropAspect.map { $0 * frame.height / frame.width })
                }
                .onEnded { _ in start = nil })
    }
}

struct HandleDot: View {
    var body: some View {
        Circle().fill(Theme.knob).overlay { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) }.frame(width: 11, height: 11)
            .shadow(color: .black.opacity(0.25), radius: 2).allowsHitTesting(false)
    }
}

/// Four loose corners. What lies between them is pulled out into a rectangle.
struct CornerOverlay: View {
    @EnvironmentObject var model: EditorModel
    let frame: CGRect
    @State private var start: CornerCrop?
    private let grip: CGFloat = Platform.isTouch ? 44 : 34

    var body: some View {
        if let c = model.settings.corners {
            let p = c.points.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) }
            let outline = Path { path in path.addLines(p); path.closeSubpath() }
            ZStack(alignment: .topLeading) {
                Path { path in path.addRect(frame.insetBy(dx: -1, dy: -1)); path.addPath(outline) }
                    .fill(Theme.canvas.opacity(0.74), style: FillStyle(eoFill: true))
                Path { path in
                    func between(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
                    for t in [1.0 / 3, 2.0 / 3] as [CGFloat] {
                        path.move(to: between(p[0], p[1], t)); path.addLine(to: between(p[3], p[2], t))
                        path.move(to: between(p[0], p[3], t)); path.addLine(to: between(p[1], p[2], t))
                    }
                }
                .stroke(.white.opacity(0.55), lineWidth: 0.75)
                outline.stroke(Theme.accent, lineWidth: 1.5)
                ForEach(0..<4) { i in
                    HandleDot().position(p[i])
                    Color.clear.contentShape(Rectangle()).frame(width: grip, height: grip).offset(x: p[i].x - grip / 2, y: p[i].y - grip / 2)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { g in
                                if start == nil { start = c }
                                model.settings.corners = CropMath.drag(start!, corner: i, dx: g.translation.width / frame.width, dy: g.translation.height / frame.height)
                            }
                            .onEnded { _ in start = nil })
                }
            }
        }
    }
}
