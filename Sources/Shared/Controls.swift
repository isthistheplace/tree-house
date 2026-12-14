import PhotoCore
import SwiftUI

/// One setting: name, value and slider. Double-click anywhere on it to reset.
/// Click the number to type a value.
struct AdjustSlider: View {
    let name: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var neutral = 0.0
    var decimals = 0
    var track: [Color]?
    /// Tells apart controls with the same name in the app's own checks.
    var id: String?
    @State private var typing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    private var changed: Bool { abs(value - neutral) > 1e-9 }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 3) {
            HStack {
                Text(name).foregroundStyle(changed ? Theme.ink : Theme.muted)
                Spacer()
                number
            }
            .font(Theme.font(12))
            TrackSlider(value: Binding(get: { value }, set: { value = rounded($0) }), range: range, neutral: neutral, track: track, reset: reset)
                .frame(height: 16)
                .accessibilityRepresentation { Slider(value: $value, in: range) { Text(name) } }
                .uiCheck(id ?? name)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: reset)
        .help("Double-click to reset")
        #else
        // The whole row is the slider, so a finger never has to hit the knob.
        VStack(spacing: 2) {
            HStack {
                Text(name).foregroundStyle(changed ? Theme.ink : Theme.muted)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(changed ? Theme.accent : Theme.muted)
            }
            .font(Theme.font(12)).lineLimit(1)
            TrackLine(value: value, range: range, neutral: neutral, track: track).frame(height: 24)
        }
        .overlay {
            SlidePad(began: { start = value }, moved: { move($0) }, tapped: { if $0 > 0.75 { text = format(value); typing = true } }, doubleTapped: reset)
        }
        .accessibilityRepresentation { Slider(value: $value, in: range) { Text(name) } }
        .alert(name, isPresented: $typing) {
            TextField("Value", text: $text).keyboardType(.numbersAndPunctuation)
            Button("Set") { typing = true; finish() }
            Button("Reset", action: reset)
            Button("Cancel", role: .cancel) {}
        } message: { Text("From \(format(range.lowerBound)) to \(format(range.upperBound))") }
        #endif
    }

    #if os(iOS)
    @State private var start = 0.0
    private func move(_ part: CGFloat) {
        value = rounded(min(max(start + Double(part) * (range.upperBound - range.lowerBound), range.lowerBound), range.upperBound))
    }
    #endif

    private func reset() { typing = false; value = neutral }

    #if os(macOS)
    @ViewBuilder private var number: some View {
        if typing {
            TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 60)
                .focused($focused)
                .onSubmit(finish)
                .onExitCommand { typing = false }
                .onChange(of: focused) { if !focused { finish() } }
                .onAppear { focused = true }
                .accessibilityLabel("\(name) value")
        } else {
            Text(format(value)).monospacedDigit().foregroundStyle(changed ? Theme.accent : Theme.muted)
                .frame(minWidth: 44, alignment: .trailing).contentShape(Rectangle())
                .gesture(TapGesture(count: 2).onEnded(reset).exclusively(before: TapGesture().onEnded { text = format(value); typing = true }))
                .accessibilityHidden(true)
        }
    }
    #endif

    private func finish() {
        guard typing else { return }
        typing = false
        if text != format(value), let v = Double(text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")) {
            value = rounded(min(max(v, range.lowerBound), range.upperBound))
        }
    }

    private func format(_ v: Double) -> String {
        let s = String(format: "%.\(decimals)f", v)
        return s.hasPrefix("-") && Double(s) == 0 ? String(s.dropFirst()) : s
    }

    private func rounded(_ v: Double) -> Double {
        let k = pow(10, Double(decimals))
        return (v * k).rounded() / k
    }
}

/// A thin line with a round knob, filled from the neutral value.
struct TrackLine: View {
    let value: Double
    let range: ClosedRange<Double>
    let neutral: Double
    let track: [Color]?
    static let knob: CGFloat = Platform.isTouch ? 20 : 13

    var body: some View {
        GeometryReader { geo in
            let knob = Self.knob, w = geo.size.width - knob, line: CGFloat = Platform.isTouch ? 4 : 3
            let x = position(value) * w + knob / 2, zero = position(neutral) * w + knob / 2
            ZStack(alignment: .leading) {
                if let track {
                    LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing).frame(height: line).clipShape(Capsule())
                } else {
                    Capsule().fill(Theme.track).frame(height: line)
                    Capsule().fill(Theme.accent).frame(width: abs(x - zero), height: line).offset(x: min(x, zero))
                }
                Circle().fill(Theme.knob).overlay { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) }
                    .frame(width: knob, height: knob).offset(x: x - knob / 2)
            }
            .frame(maxHeight: .infinity)
        }
    }

    func position(_ v: Double) -> CGFloat {
        CGFloat((min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound))
    }
}

struct TrackSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let neutral: Double
    let track: [Color]?
    let reset: () -> Void
    private var line: TrackLine { TrackLine(value: value, range: range, neutral: neutral, track: track) }

    #if os(macOS)
    @State private var grab: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let knob = TrackLine.knob, w = geo.size.width - knob, x = line.position(value) * w + knob / 2
            line
                .contentShape(Rectangle())
                .gesture(TapGesture(count: 2).onEnded(reset).exclusively(before: SpatialTapGesture().onEnded { move(to: $0.location.x, w) }))
                .simultaneousGesture(DragGesture(minimumDistance: 2)
                    .onChanged { g in
                        // Grabbing the knob off-centre must not make it jump.
                        if grab == nil { grab = abs(g.startLocation.x - x) <= knob ? g.startLocation.x - x : 0 }
                        move(to: g.location.x - grab!, w)
                    }
                    .onEnded { _ in grab = nil })
        }
    }

    private func move(to x: CGFloat, _ w: CGFloat) {
        let t = Double(min(max((x - TrackLine.knob / 2) / max(w, 1), 0), 1))
        value = range.lowerBound + t * (range.upperBound - range.lowerBound)
    }
    #else
    @State private var start = 0.0
    var body: some View {
        line.overlay {
            SlidePad(began: { start = value },
                     moved: { value = min(max(start + Double($0) * (range.upperBound - range.lowerBound), range.lowerBound), range.upperBound) },
                     tapped: { _ in }, doubleTapped: reset)
        }
    }
    #endif
}

struct Panel<Content: View>: View {
    let title: String
    let changed: Bool
    let onReset: () -> Void
    @ViewBuilder var content: Content
    @State private var open: Bool

    init(_ title: String, open: Bool = true, changed: Bool, onReset: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title; self.changed = changed; self.onReset = onReset
        self.content = content(); _open = State(initialValue: open)
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Button { open.toggle() } label: {
                    HStack(spacing: 7) {
                        Text(title).font(Theme.font(13, .semibold))
                        Image(systemName: "chevron.right").font(Theme.font(9, .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Theme.muted)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).uiCheck("panel " + title)
                if changed {
                    Button("Reset", action: onReset).buttonStyle(.plain).font(Theme.font(11.5)).foregroundStyle(Theme.accent)
                }
            }
            if open { content }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1).padding(.horizontal, 18) }
        #else
        // On iPhone one panel shows at a time, chosen from a row of names above it.
        VStack(alignment: .leading, spacing: 10) {
            if shownPanel == title {
                content
                if changed {
                    Button("Reset \(title.lowercased())", action: onReset).buttonStyle(QuietButton(outlined: true)).frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 18)
        .preference(key: PanelNames.self, value: [PanelName(title: title, changed: changed)])
        #endif
    }
    #if os(iOS)
    @Environment(\.shownPanel) private var shownPanel
    #endif
}

struct HistogramView: View {
    let histogram: Histogram
    @AppStorage("histogramShowsColor") private var showsColor = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 6) {
            Canvas { ctx, size in
                if showsColor {
                    let dark = scheme == .dark
                    ctx.blendMode = dark ? .screen : .multiply
                    for (bins, color) in [(histogram.red, dark ? Color(red: 0.62, green: 0.2, blue: 0.18) : Color(red: 0.98, green: 0.62, blue: 0.58)),
                                          (histogram.green, dark ? Color(red: 0.16, green: 0.5, blue: 0.24) : Color(red: 0.62, green: 0.86, blue: 0.64)),
                                          (histogram.blue, dark ? Color(red: 0.16, green: 0.32, blue: 0.66) : Color(red: 0.6, green: 0.73, blue: 0.98))] {
                        ctx.fill(shape(bins, size), with: .color(color))
                    }
                } else {
                    ctx.fill(shape(histogram.brightness, size), with: .color(Theme.accent.opacity(0.75)))
                }
            }
            .frame(height: 76)
            .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
            .accessibilityLabel(showsColor ? "Color histogram" : "Brightness histogram")
            HStack {
                Text("Black \(percent(histogram.clippedShadows))")
                Spacer()
                Text("Blown out \(percent(histogram.clippedHighlights))")
            }
            .font(Theme.font(11)).monospacedDigit().foregroundStyle(Theme.muted)
            .help("Share of the photo with no detail left in the darkest or brightest tones")
            Choices(options: [("Brightness", false), ("Color", true)], selection: $showsColor)
        }
    }

    private func shape(_ bins: [Float], _ size: CGSize) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: size.height))
        for (i, v) in bins.enumerated() {
            p.addLine(to: CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height * (1 - CGFloat(v).squareRoot() * 0.96)))
        }
        p.addLine(to: CGPoint(x: size.width, y: size.height))
        return p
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
            switch self { case .rgb: return Theme.ink; case .red: return Color(red: 0.8, green: 0.25, blue: 0.22)
            case .green: return Color(red: 0.2, green: 0.6, blue: 0.3); case .blue: return Color(red: 0.28, green: 0.48, blue: 0.92) }
        }
    }

    private var points: [CurvePoint] {
        get { curves[keyPath: channel.path] }
        nonmutating set { curves[keyPath: channel.path] = newValue }
    }

    var body: some View {
        Choices(options: Channel.allCases.map { ($0.rawValue, $0) }, selection: $channel)
        GeometryReader { geo in
            let size = geo.size
            Canvas { ctx, size in draw(ctx, size) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { remove(near: $0.location, size) })
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { drag($0, size) }.onEnded { _ in dragging = nil })
        }
        #if os(macOS)
        .aspectRatio(1, contentMode: .fit)
        #else
        .frame(height: 186)
        #endif
        .overlay { Rectangle().strokeBorder(Theme.line) }
        .uiCheck("curve")
        .help("Click to add a point, drag to shape, double-click a point to remove it")
        .accessibilityLabel("Tone curve")
    }

    private func spot(_ p: CurvePoint, _ s: CGSize) -> CGPoint { CGPoint(x: p.x * s.width, y: (1 - p.y) * s.height) }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        if let h = histogram {
            let bins = channel == .red ? h.red : channel == .green ? h.green : channel == .blue ? h.blue : h.brightness
            var p = Path(); p.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in bins.enumerated() {
                p.addLine(to: CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height * (1 - CGFloat(v).squareRoot() * 0.8)))
            }
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            ctx.fill(p, with: .color(Theme.wash))
        }
        var grid = Path()
        for i in 1...3 {
            let x = size.width * CGFloat(i) / 4, y = size.height * CGFloat(i) / 4
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        grid.move(to: CGPoint(x: 0, y: size.height)); grid.addLine(to: CGPoint(x: size.width, y: 0))
        ctx.stroke(grid, with: .color(Theme.line), lineWidth: 0.5)

        for c in Channel.allCases where c == channel || curves[keyPath: c.path] != ToneCurves.identity {
            let m = CurveMath(curves[keyPath: c.path])
            var p = Path()
            for i in 0...128 {
                let x = Double(i) / 128, pt = spot(CurvePoint(x, m.value(at: x)), size)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(c.color.opacity(c == channel ? 1 : 0.4)), lineWidth: c == channel ? 1.5 : 1)
        }
        let dot: CGFloat = Platform.isTouch ? 6 : 4
        for p in points {
            let c = spot(p, size)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - dot, y: c.y - dot, width: 2 * dot, height: 2 * dot)), with: .color(channel.color))
        }
    }

    private func nearest(_ at: CGPoint, _ size: CGSize) -> Int? {
        let d = points.map { p -> CGFloat in let c = spot(p, size); return hypot(c.x - at.x, c.y - at.y) }
        guard let i = d.indices.min(by: { d[$0] < d[$1] }), d[i] < 14 * Platform.reach else { return nil }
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
