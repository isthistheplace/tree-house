import PhotoCore
import SwiftUI
import UIKit

/// The photo, with whatever the current tool draws on top.
struct PhoneCanvas: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport
    @Environment(\.displayScale) private var displayScale
    @StateObject private var pointer = Pointer()
    @AppStorage("grid") private var grid = GridKind.off
    @AppStorage("gridColumns") private var columns = 8.0
    @AppStorage("rulers") private var rulers = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.canvas
                if model.source != nil {
                    PhotoLayer()
                    if grid != .off, !(model.tool == .crop && model.cropsCorners) {
                        GridOverlay(kind: grid, columns: Int(columns), rect: model.tool == .crop ? cropBox : viewport.photoRect)
                    }
                    if !model.showOriginal { AreaOverlay() }
                    if rulers { GuideLines() }
                    if model.tool == .crop {
                        if model.cropsCorners { CornerOverlay(frame: viewport.photoRect) } else { CropOverlay(frame: viewport.photoRect, showsThirds: grid == .off) }
                    } else {
                        TouchPad(model: model, pointer: pointer).frame(width: geo.size.width, height: geo.size.height)
                            .accessibilityElement().accessibilityLabel("Photo").accessibilityAddTraits(.isImage)
                    }
                    if rulers { Rulers(pointer: pointer, size: geo.size) }
                    if model.tool == .mask, model.painting { BrushRing(pointer: pointer) }
                }
                if model.isLoading || (model.source != nil && model.rendered == nil) {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // A zoomed photo is larger than the canvas; nothing may spill over the bars around it.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .clipped()
            .overlay(alignment: .bottom) { banner.padding(12) }
            .overlay(alignment: .top) { if model.showOriginal { Text("Before").modifier(Pill()).padding(rulers ? 30 : 12) } }
            .onChange(of: geo.size, initial: true) { viewport.setView(size: geo.size, pixelScale: displayScale) }
            .onChange(of: displayScale) { viewport.setView(size: geo.size, pixelScale: displayScale) }
        }
    }

    private var cropBox: CGRect {
        let c = model.settings.crop, f = viewport.photoRect
        return CGRect(x: f.minX + c.x * f.width, y: f.minY + c.y * f.height, width: c.width * f.width, height: c.height * f.height)
    }

    @ViewBuilder private var banner: some View {
        if model.isExporting || model.busy != nil {
            HStack(spacing: 10) { ProgressView(); Text(model.busy ?? "Exporting…") }.modifier(Pill())
        } else if model.tool == .whiteBalance {
            picking("Tap something neutral grey")
        } else if model.pickingColor {
            picking("Tap the color to change")
        } else if let n = model.notice {
            Text(n.text).multilineTextAlignment(.center).modifier(Pill()).allowsHitTesting(false)
        }
    }

    private func picking(_ text: String) -> some View {
        HStack(spacing: 12) {
            Text(text)
            Button("Stop") { _ = model.escape() }.buttonStyle(.plain).foregroundStyle(Theme.accent).fontWeight(.medium)
        }
        .modifier(Pill())
    }
}

/// One finger paints, drags handles or moves a zoomed photo. Two fingers zoom and move at any time.
private struct TouchPad: UIViewRepresentable {
    let model: EditorModel
    let pointer: Pointer

    func makeCoordinator() -> Touches { Touches(model, pointer) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), t = context.coordinator
        view.isMultipleTouchEnabled = true
        let double = UITapGestureRecognizer(target: t, action: #selector(Touches.doubleTap))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: t, action: #selector(Touches.tap))
        single.require(toFail: double)
        let drag = UIPanGestureRecognizer(target: t, action: #selector(Touches.drag))
        drag.maximumNumberOfTouches = 1
        t.spread.addTarget(t, action: #selector(Touches.two))
        t.slide.addTarget(t, action: #selector(Touches.two))
        t.slide.minimumNumberOfTouches = 2; t.slide.maximumNumberOfTouches = 2
        t.spread.delegate = t; t.slide.delegate = t
        for g in [double, single, drag, t.spread, t.slide] { view.addGestureRecognizer(g) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor private final class Touches: NSObject, UIGestureRecognizerDelegate {
    private enum Drag { case pan(CGPoint), paint, area(AreaShape.Handle, Area), guide(UUID, Bool), nothing }

    let spread = UIPinchGestureRecognizer(), slide = UIPanGestureRecognizer()
    private let model: EditorModel, pointer: Pointer
    private var viewport: Viewport { model.viewport }
    private var current = Drag.nothing
    /// Where a drag began. A pan is only recognized after the finger has moved a little.
    private var origin = CGPoint.zero
    /// The zoom and the spot of the photo between two fingers when they came down.
    private var held: (scale: CGFloat, photo: CGPoint)?

    init(_ model: EditorModel, _ pointer: Pointer) { self.model = model; self.pointer = pointer }

    private var brushing: Bool { model.tool == .mask && model.painting && model.currentMask != nil }

    @objc func tap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: g.view)
        if model.tool == .whiteBalance { model.pickWhiteBalance(at: p) }
        else if model.pickingColor { model.pickColor(at: p) }
        else if brushing { model.beginDrag(); model.paint(at: p, first: true); model.endDrag() }
    }

    @objc func doubleTap(_ g: UITapGestureRecognizer) {
        if brushing || model.pickingColor || model.tool == .whiteBalance { tap(g) } else { viewport.toggle(at: g.location(in: g.view)) }
    }

    // MARK: One finger

    @objc func drag(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: g.view), d = g.translation(in: g.view)
        switch g.state {
        case .began:
            origin = CGPoint(x: p.x - d.x, y: p.y - d.y)
            current = begin(origin)
            move(to: p, by: d)
        case .changed: move(to: p, by: d)
        case .ended, .cancelled, .failed:
            // Dropping a guide back on its ruler, or off the photo, removes it.
            if case .guide(let id, let vertical) = current, let guide = model.guides.first(where: { $0.id == id }),
               !(0...1).contains(guide.at) || (vertical ? p.x : p.y) < Rulers.thickness { model.guides.removeAll { $0.id == id } }
            current = .nothing
            pointer.at = nil
            model.endDrag()
        default: break
        }
    }

    /// One drag does one thing, decided by what is under the finger when it starts.
    private func begin(_ p: CGPoint) -> Drag {
        if model.tool == .whiteBalance || model.pickingColor { return .nothing }
        if brushing {
            model.beginDrag()
            model.paint(at: p, first: true)
            return .paint
        }
        if !model.showOriginal, let shape = AreaShape.current(model), let handle = shape.handle(near: p) { return .area(handle, shape.area) }
        if UserDefaults.standard.bool(forKey: "rulers") {
            let o = viewport.photoRect
            if let g = model.guides.first(where: { abs($0.vertical ? o.minX + $0.at * o.width - p.x : o.minY + $0.at * o.height - p.y) < 7 * Platform.reach }) {
                return .guide(g.id, g.vertical)
            }
        }
        return .pan(viewport.center)
    }

    private func move(to p: CGPoint, by d: CGPoint) {
        switch current {
        case .pan(let start): viewport.pan(from: start, by: CGSize(width: d.x, height: d.y))
        case .paint:
            pointer.at = p
            model.paint(at: p, first: false)
        case .area(let handle, let start):
            guard let shape = AreaShape.current(model) else { return }
            let next = shape.moved(handle, from: start, grabbed: origin, to: p, even: false)
            if model.tool == .mask { model.change { $0.area = next } } else { model.changeBlur { $0.area = next } }
        case .guide(let id, let vertical):
            let o = viewport.photoRect
            if let i = model.guides.firstIndex(where: { $0.id == id }) { model.guides[i].at = vertical ? (p.x - o.minX) / o.width : (p.y - o.minY) / o.height }
        case .nothing: break
        }
    }

    // MARK: Two fingers

    /// Spreading and sliding run together and share one starting point.
    @objc func two(_ g: UIGestureRecognizer) {
        func active(_ g: UIGestureRecognizer) -> Bool { g.state == .began || g.state == .changed }
        guard active(spread) || active(slide) else { held = nil; return }
        guard active(g), g.numberOfTouches >= 2 else { return } // the middle jumps when one finger lifts
        let p = g.location(in: g.view), r = viewport.photoRect
        if held == nil { held = (viewport.scale, CGPoint(x: (p.x - r.minX) / max(r.width, 1), y: (p.y - r.minY) / max(r.height, 1))) }
        guard let held else { return }
        viewport.hold(held.photo, at: p, scale: held.scale * (active(spread) ? spread.scale : 1))
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g === spread && other === slide) || (g === slide && other === spread)
    }
}
