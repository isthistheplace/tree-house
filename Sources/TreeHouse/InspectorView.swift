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
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 8)
            Theme.line.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch model.tool {
                    case .crop: CropPanel()
                    case .mask: MaskPanel()
                    case .blur: BlurPanel()
                    case .none, .whiteBalance: lightPanel; balancePanel; colorPanel; WheelsPanel(); curvePanel; effectsPanel; mixerPanel; detailPanel
                    }
                }
                .padding(.bottom, 12)
            }
            .id(model.tool == .whiteBalance ? .none : model.tool) // each tool starts at the top
            Theme.line.frame(height: 1)
            Button("Reset all edits") { model.resetAll() }.buttonStyle(QuietButton())
                .disabled(model.settings == EditSettings()).frame(height: 40)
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
                Text(model.settings.whiteBalance == nil ? "As shot" : "Custom").font(Theme.font(12)).foregroundStyle(Theme.muted)
                Spacer()
                Button { model.tool = model.tool == .whiteBalance ? .none : .whiteBalance } label: {
                    HStack(spacing: 6) { Image(systemName: "eyedropper").font(.system(size: 11)); Text("Pick neutral") }
                }
                .buttonStyle(QuietButton(selected: model.tool == .whiteBalance, outlined: true))
                .help("Click something in the photo that should be grey")
            }
            AdjustSlider(name: "Temperature", value: binding(\.temperature, shot.temperature), range: 2000...12000,
                         neutral: shot.temperature, track: Tracks.temperature)
            AdjustSlider(name: "Tint", value: binding(\.tint, shot.tint), range: -150...150,
                         neutral: shot.tint, track: Tracks.tint)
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
