import PhotoCore
import SwiftUI

/// All adjustment panels.
struct InspectorView: View {
    @EnvironmentObject var model: EditorModel
    @State private var mixerMode = MixerMode.saturation

    enum MixerMode: String, CaseIterable, Identifiable {
        case hue = "Hue", saturation = "Saturation", luminance = "Luminance"
        var id: String { rawValue }
        var path: WritableKeyPath<BandAdjustment, Double> {
            switch self { case .hue: return \.hue; case .saturation: return \.saturation; case .luminance: return \.luminance }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HistogramView(histogram: model.rendered?.histogram ?? Histogram())
                .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 10)
            Theme.line.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    lightPanel; balancePanel; colorPanel; curvePanel; effectsPanel; cropPanel; mixerPanel; detailPanel
                }
                .padding(.vertical, 6)
            }
            Theme.line.frame(height: 1)
            Button("Reset all edits") { model.resetAll() }.buttonStyle(QuietButton())
                .disabled(model.settings == EditSettings()).padding(9)
        }
        .disabled(model.source == nil)
        .opacity(model.source == nil ? 0.45 : 1)
    }

    private func reset(_ group: SettingsGroup) {
        model.settings = model.settings.applying(EditSettings(), groups: [group], for: nil)
    }
    private func changed(_ group: SettingsGroup) -> Bool {
        model.settings != model.settings.applying(EditSettings(), groups: [group], for: nil)
    }

    private var cropPanel: some View {
        Panel("Crop", changed: changed(.geometry), onReset: { reset(.geometry); model.cropAspect = nil }) {
            HStack(spacing: 4) {
                Button(model.tool == .crop ? "Done" : "Crop") { model.tool = model.tool == .crop ? .none : .crop }
                    .buttonStyle(QuietButton(selected: model.tool == .crop, outlined: true)).help("Crop (⌘K)")
                Spacer()
                iconButton("rotate.left", "Rotate left (⌘[)") { model.rotate(clockwise: false) }
                iconButton("rotate.right", "Rotate right (⌘])") { model.rotate(clockwise: true) }
                iconButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip left to right") { model.settings.flip() }
            }
            if model.tool == .crop { aspectPicker }
            AdjustSlider(name: "Straighten", value: $model.settings.straighten, range: -45...45, decimals: 1)
        }
    }

    private func iconButton(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 13)) }.buttonStyle(QuietButton()).help(help).accessibilityLabel(help)
    }

    private var aspectPicker: some View {
        HStack {
            DropDown(title: aspectName) {
                Button("Free") { model.cropAspect = nil }
                Button("Original") { setAspect(model.outputSize.width / model.outputSize.height) }
                Divider()
                ForEach(Self.aspects, id: \.0) { a in
                    Button(a.0) { setAspect(model.outputSize.width >= model.outputSize.height ? a.1 : 1 / a.1) }
                }
            }
            iconButton("rectangle.portrait.rotate", "Swap landscape and portrait") { if let a = model.cropAspect { setAspect(1 / a) } }
                .disabled(model.cropAspect == nil)
        }
    }

    private static let aspects: [(String, Double)] = [("1 : 1", 1), ("5 : 4", 1.25), ("4 : 3", 4.0 / 3), ("3 : 2", 1.5), ("16 : 9", 16.0 / 9)]

    private var aspectName: String {
        guard let a = model.cropAspect else { return "Free" }
        if let m = Self.aspects.first(where: { abs($0.1 - a) < 0.005 || abs(1 / $0.1 - a) < 0.005 }) { return m.0 }
        return "Original"
    }

    private func setAspect(_ a: Double) {
        model.cropAspect = a
        let size = model.outputSize
        model.settings.crop = CropMath.fit(model.settings.crop, ratio: a * size.height / size.width)
    }

    private var balancePanel: some View {
        let shot = model.source?.asShot ?? .init(temperature: 6500, tint: 0, isRaw: false)
        func binding(_ key: WritableKeyPath<WhiteBalance, Double>, _ fallback: Double) -> Binding<Double> {
            Binding(get: { model.settings.whiteBalance?[keyPath: key] ?? fallback }, set: { v in
                var wb = model.settings.whiteBalance ?? WhiteBalance(temperature: shot.temperature, tint: shot.tint, reference: shot)
                wb[keyPath: key] = v
                let original = abs(wb.temperature - shot.temperature) < 0.5 && abs(wb.tint - shot.tint) < 0.5
                model.settings.whiteBalance = original ? nil : wb
            })
        }
        return Panel("White balance", changed: changed(.whiteBalance), onReset: { reset(.whiteBalance) }) {
            HStack {
                Text(model.settings.whiteBalance == nil ? "As shot" : "Custom").font(Theme.font(13)).foregroundStyle(Theme.muted)
                Spacer()
                Button { model.tool = model.tool == .whiteBalance ? .none : .whiteBalance } label: {
                    HStack(spacing: 6) { Image(systemName: "eyedropper").font(.system(size: 11)); Text("Pick neutral") }
                }
                .buttonStyle(QuietButton(selected: model.tool == .whiteBalance, outlined: true))
                .help("Click something in the photo that should be grey")
            }
            AdjustSlider(name: "Temperature", value: binding(\.temperature, shot.temperature), range: 2000...12000,
                         neutral: shot.temperature, track: [Color(red: 0.4, green: 0.6, blue: 0.9), Color(white: 0.85), Color(red: 0.95, green: 0.65, blue: 0.3)])
            AdjustSlider(name: "Tint", value: binding(\.tint, shot.tint), range: -150...150,
                         neutral: shot.tint, track: [Color(red: 0.4, green: 0.75, blue: 0.45), Color(white: 0.85), Color(red: 0.85, green: 0.45, blue: 0.7)])
        }
    }

    private var lightPanel: some View {
        Panel("Light", changed: changed(.light), onReset: { reset(.light) }) {
            AdjustSlider(name: "Exposure", value: $model.settings.exposure, range: -5...5, decimals: 2)
            AdjustSlider(name: "Contrast", value: $model.settings.contrast)
            AdjustSlider(name: "Highlights", value: $model.settings.highlights)
            AdjustSlider(name: "Shadows", value: $model.settings.shadows)
            AdjustSlider(name: "Whites", value: $model.settings.whites)
            AdjustSlider(name: "Blacks", value: $model.settings.blacks)
        }
    }

    private var curvePanel: some View {
        Panel("Tone curve", changed: changed(.curves), onReset: { reset(.curves) }) {
            CurveEditor(curves: $model.settings.curves, histogram: model.rendered?.histogram)
        }
    }

    private var colorPanel: some View {
        Panel("Color", changed: model.settings.vibrance != 0 || model.settings.saturation != 0, onReset: { model.settings.vibrance = 0; model.settings.saturation = 0 }) {
            AdjustSlider(name: "Vibrance", value: $model.settings.vibrance)
            AdjustSlider(name: "Saturation", value: $model.settings.saturation)
        }
    }

    private var mixerPanel: some View {
        Panel("Color mixer", open: false, changed: model.settings.bands != EditSettings().bands, onReset: { model.settings.bands = EditSettings().bands }) {
            Choices(options: MixerMode.allCases.map { ($0.rawValue, $0) }, selection: $mixerMode)
            ForEach(ColorBand.allCases, id: \.self) { band in
                AdjustSlider(name: band.name, value: mixerBinding(band),
                             track: track(band.hue))
            }
        }
    }

    private func mixerBinding(_ band: ColorBand) -> Binding<Double> {
        let path = mixerMode.path
        return Binding(get: { model.settings.bands[band.rawValue][keyPath: path] },
                       set: { model.settings.bands[band.rawValue][keyPath: path] = $0 })
    }

    private func track(_ hue: Double) -> [Color] {
        func c(_ h: Double, _ s: Double, _ b: Double) -> Color {
            Color(hue: (h + 360).truncatingRemainder(dividingBy: 360) / 360, saturation: s, brightness: b)
        }
        switch mixerMode {
        case .hue: return [c(hue - 30, 0.8, 0.85), c(hue, 0.8, 0.85), c(hue + 30, 0.8, 0.85)]
        case .saturation: return [c(hue, 0, 0.5), c(hue, 0.85, 0.85)]
        case .luminance: return [c(hue, 0.8, 0.2), c(hue, 0.5, 1)]
        }
    }

    private var effectsPanel: some View {
        Panel("Effects", changed: changed(.effects), onReset: { reset(.effects) }) {
            AdjustSlider(name: "Clarity", value: $model.settings.clarity)
            AdjustSlider(name: "Vignette", value: $model.settings.vignette)
            AdjustSlider(name: "Grain", value: $model.settings.grainAmount, range: 0...100)
            if model.settings.grainAmount > 0 {
                AdjustSlider(name: "Grain size", value: $model.settings.grainSize, range: 0...100, neutral: 25)
                AdjustSlider(name: "Grain roughness", value: $model.settings.grainRoughness, range: 0...100, neutral: 50)
            }
        }
    }

    private var detailPanel: some View {
        Panel("Detail", open: false, changed: changed(.detail), onReset: { reset(.detail) }) {
            AdjustSlider(name: "Sharpening", value: $model.settings.sharpening, range: 0...100)
            AdjustSlider(name: "Noise reduction", value: $model.settings.noiseReduction, range: 0...100)
            Text("View at 100% to judge sharpening, noise and grain.").font(Theme.font(12)).foregroundStyle(Theme.muted)
        }
    }
}
