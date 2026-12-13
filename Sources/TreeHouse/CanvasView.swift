import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

/// The photo itself, with panning, zooming, the crop frame and the white balance picker.
struct CanvasView: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.displayScale) private var displayScale
    @State private var panStart: CGPoint?
    @State private var hovering = false
    @State private var scrollMonitor: Any?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color(white: 0.09)
                if model.source != nil {
                    photo
                    if model.tool == .crop { CropOverlay(frame: model.photoRect) }
                } else if !model.isLoading { emptyState }
                if model.isLoading || (model.source != nil && model.rendered == nil) {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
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
            .onHover { hovering = $0 }
            .onChange(of: geo.size, initial: true) { model.setView(size: geo.size, pixelScale: displayScale) }
            .onChange(of: displayScale) { model.setView(size: geo.size, pixelScale: displayScale) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            model.open(url)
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
                Image(decorative: v.image, scale: 1)
                    .resizable()
                    .interpolation(model.zoom == .double ? .none : .high)
                    .frame(width: max(v.region.width * r.width, 1), height: max(v.region.height * r.height, 1))
                    .offset(x: r.minX + v.region.minX * r.width, y: r.minY + v.region.minY * r.height)
            }
        }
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
        VStack(spacing: 14) {
            Image(systemName: "photo").font(.system(size: 44)).foregroundStyle(.tertiary)
            Text("Drop a photo here").font(.title3)
            Text("RAW, JPEG, HEIC, PNG or TIFF").foregroundStyle(.secondary)
            Button("Open Photo…") { model.openPanel() }.controlSize(.large)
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
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.controlSize(.small)
                }
            }
            .modifier(Pill())
        }
    }

    private func tag(_ text: String) -> some View { Text(text).font(.callout.weight(.medium)).modifier(Pill()).padding(12) }
}

private struct Pill: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: Capsule())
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
                .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
            Path { p in // rule of thirds
                for i in 1...2 {
                    let x = box.minX + box.width * CGFloat(i) / 3, y = box.minY + box.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: box.minY)); p.addLine(to: CGPoint(x: x, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y))
                }
            }
            .stroke(.white.opacity(0.35), lineWidth: 0.5)
            Path(box).stroke(.white, lineWidth: 1)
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
                    Circle().fill(.white).frame(width: 9, height: 9).position(x: x, y: y).allowsHitTesting(false)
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
