import PhotoCore
import SwiftUI

/// Labelled slider with a number you can type. Double-click the name to reset it.
struct AdjustSlider: View {
    let name: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var neutral = 0.0
    var decimals = 0
    var track: [Color]?

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(name).foregroundStyle(value == neutral ? .secondary : .primary)
                    .onTapGesture(count: 2) { value = neutral }
                    .help("Double-click to reset")
                Spacer()
                TextField("", value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                          format: .number.precision(.fractionLength(decimals)).grouping(.never))
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 52)
                    .accessibilityLabel("\(name) value")
            }
            .font(.system(size: 11.5))
            if let track {
                LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing)
                    .frame(height: 3).clipShape(Capsule()).padding(.horizontal, 6)
            }
            Slider(value: Binding(get: { value }, set: { value = rounded($0) }), in: range)
                .controlSize(.mini).labelsHidden().accessibilityLabel(name)
        }
    }

    private func rounded(_ v: Double) -> Double {
        let k = pow(10, Double(decimals))
        return (v * k).rounded() / k
    }
}

struct Panel<Content: View>: View {
    let title: String
    var onReset: (() -> Void)?
    @ViewBuilder var content: Content
    @State private var open: Bool

    init(_ title: String, open: Bool = true, onReset: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.onReset = onReset; self.content = content(); _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button { open.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.secondary)
                        Text(title).font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open, let onReset {
                    Button("Reset", action: onReset).buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if open { content }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        Divider()
    }
}

struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        VStack(spacing: 4) {
            Canvas { ctx, size in
                ctx.blendMode = .screen
                for (bins, color) in [(histogram.red, Color(red: 0.9, green: 0.2, blue: 0.2)),
                                      (histogram.green, Color(red: 0.2, green: 0.75, blue: 0.25)),
                                      (histogram.blue, Color(red: 0.25, green: 0.4, blue: 1))] {
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: size.height))
                    for (i, v) in bins.enumerated() {
                        p.addLine(to: CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height * (1 - CGFloat(v).squareRoot() * 0.96)))
                    }
                    p.addLine(to: CGPoint(x: size.width, y: size.height))
                    ctx.fill(p, with: .color(color))
                }
            }
            .frame(height: 84)
            .background(Color(white: 0.07))
            HStack {
                Text("Black \(percent(histogram.clippedShadows))")
                Spacer()
                Text("Blown out \(percent(histogram.clippedHighlights))")
            }
            .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
            .help("Share of the photo with no detail left in the darkest or brightest tones")
        }
        .accessibilityLabel("Histogram")
    }

    private func percent(_ v: Double) -> String { v > 0 && v < 0.001 ? "<0.1%" : String(format: "%.1f%%", v * 100) }
}

/// Click to add a point, drag to move it, double-click a point to remove it.
struct CurveEditor: View {
    @Binding var curves: ToneCurves
    let histogram: Histogram?
    @State private var channel = Channel.rgb
    @State private var dragging: Int?

    enum Channel: String, CaseIterable, Identifiable {
        case rgb = "RGB", red = "Red", green = "Green", blue = "Blue"
        var id: String { rawValue }
        var path: WritableKeyPath<ToneCurves, [CurvePoint]> {
            switch self { case .rgb: return \.rgb; case .red: return \.red; case .green: return \.green; case .blue: return \.blue }
        }
        var color: Color {
            switch self { case .rgb: return .white; case .red: return Color(red: 1, green: 0.4, blue: 0.4)
            case .green: return Color(red: 0.4, green: 0.9, blue: 0.45); case .blue: return Color(red: 0.45, green: 0.6, blue: 1) }
        }
    }

    private var points: [CurvePoint] {
        get { curves[keyPath: channel.path] }
        nonmutating set { curves[keyPath: channel.path] = newValue }
    }

    var body: some View {
        Picker("Channel", selection: $channel) { ForEach(Channel.allCases) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
        GeometryReader { geo in
            let size = geo.size
            Canvas { ctx, size in draw(ctx, size) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { remove(near: $0.location, size) })
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { drag($0, size) }.onEnded { _ in dragging = nil })
        }
        .aspectRatio(1, contentMode: .fit)
        .background(Color(white: 0.07))
        .help("Click to add a point, drag to shape, double-click a point to remove it")
        .accessibilityLabel("Tone curve")
    }

    private func spot(_ p: CurvePoint, _ s: CGSize) -> CGPoint { CGPoint(x: p.x * s.width, y: (1 - p.y) * s.height) }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        if let h = histogram {
            let bins = channel == .red ? h.red : channel == .green ? h.green : channel == .blue ? h.blue
                : zip(h.red, zip(h.green, h.blue)).map { ($0 + $1.0 + $1.1) / 3 }
            var p = Path(); p.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in bins.enumerated() {
                p.addLine(to: CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height * (1 - CGFloat(v).squareRoot() * 0.8)))
            }
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            ctx.fill(p, with: .color(.white.opacity(0.09)))
        }
        var grid = Path()
        for i in 1...3 {
            let x = size.width * CGFloat(i) / 4, y = size.height * CGFloat(i) / 4
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        grid.move(to: CGPoint(x: 0, y: size.height)); grid.addLine(to: CGPoint(x: size.width, y: 0))
        ctx.stroke(grid, with: .color(.white.opacity(0.12)), lineWidth: 0.5)

        for c in Channel.allCases where c == channel || curves[keyPath: c.path] != ToneCurves.identity {
            let m = CurveMath(curves[keyPath: c.path])
            var p = Path()
            for i in 0...128 {
                let x = Double(i) / 128, pt = spot(CurvePoint(x, m.value(at: x)), size)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(c.color.opacity(c == channel ? 1 : 0.4)), lineWidth: c == channel ? 1.5 : 1)
        }
        for p in points {
            let c = spot(p, size)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(channel.color))
        }
    }

    private func nearest(_ at: CGPoint, _ size: CGSize) -> Int? {
        let d = points.map { p -> CGFloat in let c = spot(p, size); return hypot(c.x - at.x, c.y - at.y) }
        guard let i = d.indices.min(by: { d[$0] < d[$1] }), d[i] < 14 else { return nil }
        return i
    }

    private func drag(_ g: DragGesture.Value, _ size: CGSize) {
        let x = min(max(g.location.x / size.width, 0), 1), y = min(max(1 - g.location.y / size.height, 0), 1)
        if dragging == nil {
            if let i = nearest(g.startLocation, size) { dragging = i } else {
                guard points.count < 16 else { return }
                let i = points.firstIndex { $0.x > x } ?? points.count
                // Beyond the end points there is nothing to bend, so grab the end instead.
                if i == 0 { dragging = 0 } else if i == points.count { dragging = points.count - 1 } else {
                    points.insert(CurvePoint(x, y), at: i); dragging = i
                }
            }
        }
        guard let i = dragging, points.indices.contains(i), g.translation != .zero else { return }
        let lo = i > 0 ? points[i - 1].x + 0.01 : 0, hi = i < points.count - 1 ? points[i + 1].x - 0.01 : 1
        points[i] = CurvePoint(min(max(x, lo), max(lo, hi)), y)
    }

    private func remove(near at: CGPoint, _ size: CGSize) {
        guard let i = nearest(at, size), i > 0, i < points.count - 1 else { return }
        points.remove(at: i)
        dragging = nil
    }
}
