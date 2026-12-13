import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

/// The photo itself, with panning, zooming, the crop frame and the white balance picker.
struct CanvasView: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.displayScale) private var displayScale
    @State private var panStart: CGPoint?
    @State private var pinched: CGFloat = 1
    @State private var hovering = false
    @State private var scrollMonitor: Any?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.background
                if model.source != nil {
                    photo
                    if model.tool == .crop { CropOverlay(frame: model.photoRect) }
                } else if !model.isLoading { emptyState }
                if model.isLoading || (model.source != nil && model.rendered == nil) {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .uiCheck("canvas")
            .contentShape(Rectangle())
            .clipped()
            .overlay(alignment: .bottom) { banner.padding(16) }
            .overlay(alignment: .top) { if model.showOriginal { tag("Before") } }
            .gesture(SpatialTapGesture(count: 2).onEnded {
                if model.source != nil, model.tool == .none { model.toggleZoom(at: $0.location) }
            })
            .simultaneousGesture(SpatialTapGesture().onEnded {
                if model.tool == .whiteBalance { model.pickWhiteBalance(at: model.photoPoint($0.location)) }
            })
            .simultaneousGesture(pan, including: model.tool == .none ? .all : .subviews)
            .simultaneousGesture(pinch)
            .onHover { hovering = $0 }
            .onChange(of: geo.size, initial: true) { model.setView(size: geo.size, pixelScale: displayScale) }
            .onChange(of: displayScale) { model.setView(size: geo.size, pixelScale: displayScale) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.add(files)
            return true
        }
        .onAppear {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                guard hovering, model.zoom != .fit, model.sheet == nil else { return e }
                let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
                model.pan(from: model.center, by: CGSize(width: e.scrollingDeltaX * k, height: e.scrollingDeltaY * k))
                return nil
            }
        }
        .onDisappear { if let m = scrollMonitor { NSEvent.removeMonitor(m) } }
    }

    private var photo: some View {
        // The last image stays in place until the next one is ready, so panning never flickers.
        let r = model.photoRect
        return Group {
            if let v = model.rendered {
                let w = v.region.width * r.width, h = v.region.height * r.height
                // Match pixels one to one whenever possible: resampling would undo the dithering.
                let native = CGSize(width: CGFloat(v.image.width) / model.pixelScale, height: CGFloat(v.image.height) / model.pixelScale)
                let exact = abs(native.width - w) < 2 && abs(native.height - h) < 2
                Image(decorative: v.image, scale: 1)
                    .resizable()
                    .interpolation(exact || model.effectiveZoom >= 2 ? .none : .high)
                    .frame(width: max(exact ? native.width : w, 1), height: max(exact ? native.height : h, 1))
                    .offset(x: snap(r.minX + v.region.minX * r.width), y: snap(r.minY + v.region.minY * r.height))
            }
        }
    }

    private func snap(_ v: CGFloat) -> CGFloat { (v * model.pixelScale).rounded() / model.pixelScale }

    /// Pinching steps through the zoom levels.
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { g in
                if g.magnification > pinched * 1.2 { pinched = g.magnification; model.zoomIn() }
                else if g.magnification < pinched / 1.2 { pinched = g.magnification; model.zoomOut() }
            }
            .onEnded { _ in pinched = 1 }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { g in
                guard model.zoom != .fit else { return }
                if panStart == nil { panStart = model.center }
                model.pan(from: panStart!, by: g.translation)
            }
            .onEnded { _ in panStart = nil }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            TreeMark().stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 120, height: 120)
            Text("What would you like to edit?").font(Theme.font(26))
            Text("Drop photos here, or choose them from your Mac.").font(Theme.font(14)).foregroundStyle(Theme.muted)
            Button("Open Photos") { model.openPanel() }.buttonStyle(MainButton()).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var banner: some View {
        if model.isExporting {
            HStack { ProgressView().controlSize(.small); Text("Exporting…") }.modifier(Pill())
        } else if model.tool == .whiteBalance {
            Text("Click something that should be neutral grey").modifier(Pill())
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

    private func tag(_ text: String) -> some View { Text(text).modifier(Pill()).padding(12) }
}

private struct Pill: ViewModifier {
    func body(content: Content) -> some View {
        content.font(Theme.font(13)).padding(.horizontal, 16).padding(.vertical, 9)
            .background(Theme.background, in: Capsule())
            .overlay { Capsule().strokeBorder(Theme.line) }
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }
}

/// Draggable crop frame. Drag an edge or corner to resize, or the middle to move.
struct CropOverlay: View {
    @EnvironmentObject var model: EditorModel
    let frame: CGRect
    @State private var start: CropRect?

    var body: some View {
        let c = model.settings.crop
        let box = CGRect(x: frame.minX + c.x * frame.width, y: frame.minY + c.y * frame.height,
                         width: c.width * frame.width, height: c.height * frame.height)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(frame.insetBy(dx: -1, dy: -1)); p.addRect(box) }
                .fill(.white.opacity(0.72), style: FillStyle(eoFill: true))
            Path { p in // rule of thirds
                for i in 1...2 {
                    let x = box.minX + box.width * CGFloat(i) / 3, y = box.minY + box.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: box.minY)); p.addLine(to: CGPoint(x: x, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y))
                }
            }
            .stroke(.white.opacity(0.55), lineWidth: 0.75)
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
                if hx != 0 && hy != 0 {
                    Circle().fill(.white).overlay { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) }.frame(width: 11, height: 11).position(x: x, y: y).allowsHitTesting(false)
                }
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
                    let size = model.outputSize
                    model.settings.crop = CropMath.drag(
                        start!, hx: hx, hy: hy, dx: g.translation.width / frame.width, dy: g.translation.height / frame.height,
                        ratio: model.cropAspect.map { $0 * size.height / size.width })
                }
                .onEnded { _ in start = nil })
    }
}
