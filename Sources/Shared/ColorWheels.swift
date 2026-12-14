import PhotoCore
import SwiftUI

/// Pick a color by dragging from the middle: direction is the color, distance is the strength.
struct WheelControl: View {
    let name: String
    @Binding var wheel: ColorWheel
    var diameter: CGFloat = 112

    var body: some View {
        VStack(spacing: 7) {
            Text(name).font(Theme.font(11.5)).foregroundStyle(wheel.isNeutral ? Theme.muted : Theme.ink)
            GeometryReader { geo in
                let r = geo.size.width / 2, a = wheel.hue * .pi / 180, d = r * 0.9 * wheel.amount / 100
                ZStack {
                    Circle().fill(AngularGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.75, brightness: 0.88) }, center: .center))
                    Circle().fill(RadialGradient(colors: [Theme.background, Theme.background.opacity(0)], center: .center, startRadius: 0, endRadius: r * 0.98))
                    Circle().strokeBorder(Theme.line)
                    Path { p in p.move(to: CGPoint(x: r, y: r)); p.addLine(to: CGPoint(x: r + cos(a) * d, y: r + sin(a) * d)) }.stroke(Theme.ink.opacity(0.35), lineWidth: 1)
                    Circle().fill(wheel.amount > 0 ? Color(hue: wheel.hue / 360, saturation: wheel.amount / 100 * 0.75, brightness: 0.92) : Theme.knob)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 2) }.frame(width: Platform.isTouch ? 20 : 14, height: Platform.isTouch ? 20 : 14).shadow(color: .black.opacity(0.35), radius: 1.5)
                        .position(x: r + cos(a) * d, y: r + sin(a) * d)
                }
                .contentShape(Circle())
                .gesture(TapGesture(count: 2).onEnded { wheel.amount = 0; wheel.hue = 0 })
                .simultaneousGesture(DragGesture(minimumDistance: 1).onChanged { g in
                    let x = g.location.x - r, y = g.location.y - r
                    var h = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
                    #if os(macOS)
                    if NSEvent.modifierFlags.contains(.shift) { h = wheel.hue } // keep the color, change the strength
                    #endif
                    wheel.hue = h.rounded(); wheel.amount = min(hypot(x, y) / (r * 0.9) * 100, 100).rounded()
                })
            }
            .frame(width: diameter, height: diameter)
            .uiCheck("wheel " + name)
            .help("Drag to add a color. Double-click to remove it. Hold Shift to change only the strength.")
            .accessibilityElement().accessibilityLabel("\(name) color").accessibilityValue(wheel.amount == 0 ? "None" : "Hue \(Int(wheel.hue)), strength \(Int(wheel.amount))")
            TrackSlider(value: Binding(get: { wheel.luminance }, set: { wheel.luminance = $0.rounded() }), range: -100...100, neutral: 0,
                        track: [Color(white: 0.2), Color(white: 0.55), Color(white: 0.95)], reset: { wheel.luminance = 0 })
                .frame(width: diameter, height: Platform.isTouch ? 22 : 14).help("Brightness of the \(name.lowercased()). Double-click to reset.")
                .accessibilityRepresentation { Slider(value: $wheel.luminance, in: -100...100) { Text("\(name) brightness") } }
            Text(wheel.isNeutral ? "None" : "\(Int(wheel.hue))° · \(Int(wheel.amount)) · \(wheel.luminance > 0 ? "+" : "")\(Int(wheel.luminance))")
                .font(Theme.font(10)).monospacedDigit().foregroundStyle(Theme.muted)
                .help("Color, strength and brightness")
        }
    }
}

struct WheelsPanel: View {
    @EnvironmentObject var model: EditorModel
    var body: some View {
        Panel("Color wheels", changed: model.settings.grade != ColorGrade(), onReset: { model.settings.grade = ColorGrade() }) {
            #if os(macOS)
            VStack(spacing: 12) {
                WheelControl(name: "Midtones", wheel: $model.settings.grade.midtones)
                HStack(spacing: 16) {
                    WheelControl(name: "Shadows", wheel: $model.settings.grade.shadows)
                    WheelControl(name: "Highlights", wheel: $model.settings.grade.highlights)
                }
            }
            .frame(maxWidth: .infinity)
            AdjustSlider(name: "Blending", value: $model.settings.grade.blending, range: 0...100, neutral: 50)
            AdjustSlider(name: "Balance", value: $model.settings.grade.balance)
            #else
            HStack(spacing: 14) {
                WheelControl(name: "Shadows", wheel: $model.settings.grade.shadows, diameter: 100)
                WheelControl(name: "Midtones", wheel: $model.settings.grade.midtones, diameter: 100)
                WheelControl(name: "Highlights", wheel: $model.settings.grade.highlights, diameter: 100)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 24) {
                AdjustSlider(name: "Blending", value: $model.settings.grade.blending, range: 0...100, neutral: 50)
                AdjustSlider(name: "Balance", value: $model.settings.grade.balance)
            }
            #endif
        }
    }
}
