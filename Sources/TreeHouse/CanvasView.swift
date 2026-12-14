import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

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
                    PhotoLayer()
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
