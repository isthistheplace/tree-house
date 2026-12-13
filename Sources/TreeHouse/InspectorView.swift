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
            HistogramView(histogram: model.rendered?.histogram ?? Histogram()).padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cropPanel; balancePanel; lightPanel; curvePanel; colorPanel; mixerPanel; effectsPanel; detailPanel
                }
            }
            Divider()
            Button("Reset All Edits") { model.resetAll() }.disabled(model.settings == EditSettings()).padding(10)
        }
    }

    private func reset(_ group: SettingsGroup) {
        model.settings = model.settings.applying(EditSettings(), groups: [group], for: nil)
    }

    private var cropPanel: some View {
        Panel("Crop & Rotate", onReset: { reset(.geometry); model.cropAspect = nil }) {
            HStack {
                Toggle(isOn: Binding(get: { model.tool == .crop }, set: { model.tool = $0 ? .crop : .none })) {
                    Label(model.tool == .crop ? "Done" : "Crop", systemImage: "crop")
                }
                .toggleStyle(.button).keyboardShortcut("k", modifiers: .command).help("Crop (⌘K)")
                Spacer()
                Button { model.rotate(clockwise: false) } label: { Image(systemName: "rotate.left") }.help("Rotate left (⌘[)")
                Button { model.rotate(clockwise: true) } label: { Image(systemName: "rotate.right") }.help("Rotate right (⌘])")
                Button { model.settings.flip() } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                    .help("Flip left to right")
            }
            if model.tool == .crop { aspectPicker }
            AdjustSlider(name: "Straighten", value: $model.settings.straighten, range: -45...45, decimals: 1)
        }
    }

    private var aspectPicker: some View {
        HStack {
            Menu(aspectName) {
                Button("Free") { model.cropAspect = nil }
                Button("Original") { setAspect(model.outputSize.width / model.outputSize.height) }
                Divider()
                ForEach(Self.aspects, id: \.0) { a in
                    Button(a.0) { setAspect(model.outputSize.width >= model.outputSize.height ? a.1 : 1 / a.1) }
                }
            }
            Button { if let a = model.cropAspect { setAspect(1 / a) } } label: { Image(systemName: "rectangle.portrait.rotate") }
                .disabled(model.cropAspect == nil).help("Swap landscape and portrait")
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
                // Text fields write back their value when they lose focus; ignore that.
                guard v != (model.settings.whiteBalance?[keyPath: key] ?? fallback.rounded()) else { return }
                var wb = model.settings.whiteBalance ?? WhiteBalance(temperature: shot.temperature, tint: shot.tint, reference: shot)
                wb[keyPath: key] = v
                model.settings.whiteBalance = wb
            })
        }
        return Panel("White Balance", onReset: { reset(.whiteBalance) }) {
            HStack {
                Text(model.settings.whiteBalance == nil ? "As shot" : "Custom").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                Toggle(isOn: Binding(get: { model.tool == .whiteBalance }, set: { model.tool = $0 ? .whiteBalance : .none })) {
                    Label("Pick neutral", systemImage: "eyedropper")
                }
                .toggleStyle(.button).controlSize(.small).help("Click something in the photo that should be grey")
            }
            AdjustSlider(name: "Temperature", value: binding(\.temperature, shot.temperature), range: 2000...12000,
                         neutral: shot.temperature, track: [.blue, .gray, .orange])
            AdjustSlider(name: "Tint", value: binding(\.tint, shot.tint), range: -150...150,
                         neutral: shot.tint, track: [.green, .gray, .pink])
        }
    }

    private var lightPanel: some View {
        Panel("Light", onReset: { reset(.light) }) {
            AdjustSlider(name: "Exposure", value: $model.settings.exposure, range: -5...5, decimals: 2)
            AdjustSlider(name: "Contrast", value: $model.settings.contrast)
            AdjustSlider(name: "Highlights", value: $model.settings.highlights)
            AdjustSlider(name: "Shadows", value: $model.settings.shadows)
            AdjustSlider(name: "Whites", value: $model.settings.whites)
            AdjustSlider(name: "Blacks", value: $model.settings.blacks)
        }
    }

    private var curvePanel: some View {
        Panel("Tone Curve", onReset: { reset(.curves) }) {
            CurveEditor(curves: $model.settings.curves, histogram: model.rendered?.histogram)
        }
    }

    private var colorPanel: some View {
        Panel("Color", onReset: { model.settings.vibrance = 0; model.settings.saturation = 0 }) {
            AdjustSlider(name: "Vibrance", value: $model.settings.vibrance)
            AdjustSlider(name: "Saturation", value: $model.settings.saturation)
        }
    }

    private var mixerPanel: some View {
        Panel("Color Mixer", open: false, onReset: { model.settings.bands = EditSettings().bands }) {
            Picker("Adjust", selection: $mixerMode) { ForEach(MixerMode.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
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
        Panel("Effects", onReset: { reset(.effects) }) {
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
        Panel("Detail", onReset: { reset(.detail) }) {
            AdjustSlider(name: "Sharpening", value: $model.settings.sharpening, range: 0...100)
            AdjustSlider(name: "Noise reduction", value: $model.settings.noiseReduction, range: 0...100)
            Text("View at 100% to judge sharpening, noise and grain.").font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}
