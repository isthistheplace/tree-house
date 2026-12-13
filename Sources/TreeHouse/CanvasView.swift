import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

/// Where the pointer is over the photo. Separate, so moving the mouse redraws only what follows it.
@MainActor final class Pointer: ObservableObject { @Published var at: CGPoint? }

/// The photo itself, with panning, zooming and whatever the current tool draws on top.
struct CanvasView: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport
    @Environment(\.displayScale) private var displayScale
    @StateObject private var pointer = Pointer()
    @State private var drag: CanvasDrag?
    @State private var pinchStart: CGFloat?
    @State private var monitors: [Any] = []
    @State private var spaceHeld = false
    @AppStorage("grid") private var grid = GridKind.off
    @AppStorage("gridColumns") private var columns = 8.0
    @AppStorage("rulers") private var rulers = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.canvas
                if model.source != nil {
                    photo
                    if grid != .off, !(model.tool == .crop && model.cropsCorners) {
                        GridOverlay(kind: grid, columns: Int(columns), rect: model.tool == .crop ? cropBox : viewport.photoRect)
                    }
                    if model.tool == .crop {
                        if model.cropsCorners { CornerOverlay(frame: viewport.photoRect) } else { CropOverlay(frame: viewport.photoRect, showsThirds: grid == .off) }
                    }
                    if !model.showOriginal { AreaOverlay() }
                    if rulers { GuideLines(); Rulers(pointer: pointer, size: geo.size) }
                    if brushing { BrushRing(pointer: pointer) }
                } else if !model.isLoading { emptyState }
                if model.isLoading || (model.source != nil && model.rendered == nil) {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // A zoomed photo is larger than the canvas; hold the canvas to its own size so that
            // nothing spills over the panels around it.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .uiCheck("canvas")
            .contentShape(Rectangle())
            .clipped()
            .overlay(alignment: .bottom) { banner.padding(16) }
            .overlay(alignment: .top) { if model.showOriginal { Text("Before").modifier(Pill()).padding(rulers ? 30 : 12) } }
            .gesture(SpatialTapGesture(count: 2).onEnded { tap in
                if model.source != nil, !brushing, !model.pickingColor, model.tool != .whiteBalance { viewport.toggle(at: tap.location) }
            })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                if model.tool == .whiteBalance { model.pickWhiteBalance(at: tap.location) }
                else if model.pickingColor { model.pickColor(at: tap.location) }
            })
            .simultaneousGesture(dragGesture, including: model.tool == .crop ? .subviews : .all)
            .simultaneousGesture(pinch)
            .onContinuousHover { phase in
                if case .active(let p) = phase {
                    pointer.at = p
                    if model.tool == .whiteBalance || model.pickingColor || brushing { NSCursor.crosshair.set() } else { NSCursor.arrow.set() }
                } else { pointer.at = nil }
            }
            .onChange(of: geo.size, initial: true) { viewport.setView(size: geo.size, pixelScale: displayScale) }
            .onChange(of: displayScale) { viewport.setView(size: geo.size, pixelScale: displayScale) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.add(files)
            return true
        }
        .onAppear(perform: listen)
        .onDisappear { monitors.forEach(NSEvent.removeMonitor); monitors = [] }
    }

    private var brushing: Bool { model.tool == .mask && model.painting && model.currentMask != nil && !spaceHeld }

    private var cropBox: CGRect {
        let c = model.settings.crop, f = viewport.photoRect
        return CGRect(x: f.minX + c.x * f.width, y: f.minY + c.y * f.height, width: c.width * f.width, height: c.height * f.height)
    }

    private var photo: some View {
        let r = viewport.photoRect, s = viewport.pixelScale
        return ZStack(alignment: .topLeading) {
            if let v = model.rendered {
                // A small version of the whole photo lies below, so zooming out never shows gaps.
                if let o = v.overview {
                    Image(decorative: o, scale: 1).resizable().interpolation(.high)
                        .frame(width: max(r.width, 1), height: max(r.height, 1)).offset(x: snap(r.minX), y: snap(r.minY))
                        .opacity(viewport.zoom == .fit ? 0 : 1)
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

    /// Scrolling pans; with ⌘ it zooms towards the pointer. Holding Space pans while painting.
    private func listen() {
        guard monitors.isEmpty else { return }
        let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard let p = pointer.at, model.source != nil, model.sheet == nil, model.tool != .crop else { return e }
            if e.modifierFlags.contains(.command) {
                let d = e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.006 : 0.12)
                viewport.follow(to: viewport.scale * exp(d), around: p)
                return nil
            }
            guard viewport.zoom != .fit else { return e }
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
            viewport.pan(from: viewport.center, by: CGSize(width: e.scrollingDeltaX * k, height: e.scrollingDeltaY * k))
            return nil
        }
        let space = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            guard e.keyCode == 49, !Typing.active, model.sheet == nil, model.source != nil, model.tool == .mask else { return e }
            spaceHeld = e.type == .keyDown
            return nil
        }
        monitors = [scroll, space].compactMap { $0 }
    }

    private var pinch: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0)
            .onChanged { g in
                if pinchStart == nil { pinchStart = viewport.scale }
                viewport.follow(to: pinchStart! * g.magnification, around: g.startLocation)
            }
            .onEnded { _ in pinchStart = nil }
    }

    /// One drag does one thing, decided by what is under the pointer when it starts.
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: brushing ? 0 : 2)
            .onChanged { g in
                guard model.source != nil else { return }
                if drag == nil { drag = begin(g.startLocation) }
                switch drag! {
                case .pan(let start): viewport.pan(from: start, by: g.translation)
                case .paint: model.paint(at: g.location, first: false)
                case .area(let handle, let start): moveArea(handle, start, g)
                case .guide(let id, let vertical):
                    let o = viewport.photoRect
                    let at = vertical ? (g.location.x - o.minX) / o.width : (g.location.y - o.minY) / o.height
                    if let i = model.guides.firstIndex(where: { $0.id == id }) { model.guides[i].at = at }
                case .nothing: break
                }
            }
            .onEnded { g in
                // Dropping a guide back on its ruler, or off the photo, removes it.
                if case .guide(let id, let vertical) = drag, let guide = model.guides.first(where: { $0.id == id }),
                   !(0...1).contains(guide.at) || (vertical ? g.location.x : g.location.y) < Rulers.thickness { model.guides.removeAll { $0.id == id } }
                drag = nil
                model.endDrag()
            }
    }

    private func begin(_ p: CGPoint) -> CanvasDrag {
        if model.tool == .whiteBalance || model.pickingColor { return .nothing }
        if brushing {
            model.beginDrag()
            model.paint(at: p, first: true)
            return .paint
        }
        if !spaceHeld, !model.showOriginal, let shape = AreaShape.current(model), let handle = shape.handle(near: p) { return .area(handle, shape.area) }
        if rulers {
            let o = viewport.photoRect
            if let g = model.guides.first(where: { abs(($0.vertical ? o.minX + $0.at * o.width - p.x : o.minY + $0.at * o.height - p.y)) < 5 }) {
                return .guide(g.id, g.vertical)
            }
        }
        return .pan(viewport.center)
    }

    private func moveArea(_ handle: AreaShape.Handle, _ start: Area, _ g: DragGesture.Value) {
        guard let shape = AreaShape.current(model) else { return }
        let next = shape.moved(handle, from: start, grabbed: g.startLocation, to: g.location, even: NSEvent.modifierFlags.contains(.shift))
        if model.tool == .mask { model.change { $0.area = next } } else { model.changeBlur { $0.area = next } }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            TreeMark().stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 110, height: 110)
            Text("What would you like to edit?").font(Theme.font(22, .medium))
            Text("Drop photos here, or choose them from your Mac.").font(Theme.font(13)).foregroundStyle(Theme.muted)
            Button("Open Photos") { model.openPanel() }.buttonStyle(MainButton()).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var banner: some View {
        if model.isExporting || model.busy != nil {
            HStack { ProgressView().controlSize(.small); Text(model.busy ?? "Exporting…") }.modifier(Pill())
        } else if model.tool == .whiteBalance {
            Text("Click something that should be neutral grey. Esc to stop.").modifier(Pill())
        } else if model.pickingColor {
            Text("Click the color you want to change. Esc to stop.").modifier(Pill())
        } else if let n = model.notice {
            HStack(spacing: 12) {
                Text(n.text)
                if let file = n.file {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(QuietButton(outlined: true))
                }
            }
            .modifier(Pill())
        }
    }
}

private enum CanvasDrag {
    case pan(CGPoint), paint, area(AreaShape.Handle, Area), guide(UUID, Bool), nothing
}

/// True while the user is typing in a text field, where keys mean letters and not commands.
@MainActor enum Typing {
    static var active: Bool { NSApp.keyWindow?.firstResponder is NSText }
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
                let w = hx == 0 ? max(box.width - 24, 12) : 24, h = hy == 0 ? max(box.height - 24, 12) : 24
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
                    Color.clear.contentShape(Rectangle()).frame(width: 34, height: 34).offset(x: p[i].x - 17, y: p[i].y - 17)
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
