import PhotoCore
import SwiftUI

/// Heading of a tool's settings, with the way out.
struct ToolHeader: View {
    @EnvironmentObject var model: EditorModel
    let title: String, hint: String
    var body: some View {
        #if os(macOS)
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.font(15, .semibold))
                Text(hint).font(Theme.font(11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Done") { model.tool = .none }.buttonStyle(QuietButton(outlined: true)).help("Close this tool (Esc)").uiCheck("done")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1).padding(.horizontal, 18) }
        #endif
    }
}

private func tiles<C: View>(_ count: Int, @ViewBuilder _ content: () -> C) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 6, content: content)
}

// MARK: Crop

struct CropPanel: View {
    @EnvironmentObject var model: EditorModel
    @State private var across = ""
    @State private var down = ""

    var body: some View {
        let s = model.settings
        ToolHeader(title: "Crop", hint: "Drag the edges or corners on the photo.")
        Panel("Proportions", changed: !s.crop.isFull || s.corners != nil, onReset: { model.settings.corners = nil; model.settings.crop = CropRect(); model.choose(.original) }) {
            Choices(options: [("Straight", false), ("Four corners", true)], selection: Binding(get: { model.cropsCorners }, set: { model.cropsCorners = $0 }))
            if model.cropsCorners {
                Text("Drag each corner by itself. The area between them is pulled out into a rectangle, which can straighten a sign or a painting, or bend the scene on purpose.")
                    .font(Theme.font(11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                tiles(4) {
                    ForEach(AspectPreset.allCases) { a in
                        Tile(name: a.rawValue, selected: model.customAspect == nil && model.aspect == a) { model.choose(a) } icon: { icon(a) }.help(a.note).uiCheck("aspect " + a.rawValue)
                    }
                    Tile(name: "Turn", selected: false) { model.turnAspect() } icon: { Image(systemName: "rectangle.portrait.rotate").font(Theme.font(15)) }
                        .help("Switch between wide and tall").disabled(model.cropAspect == nil).uiCheck("aspect turn")
                }
                HStack(spacing: 8) {
                    Text("Custom").font(Theme.font(12)).foregroundStyle(model.customAspect == nil ? Theme.muted : Theme.ink)
                    Spacer()
                    number($across, "Wide"); Text(":").foregroundStyle(Theme.muted); number($down, "Tall")
                    Button("Use", action: useCustom).buttonStyle(QuietButton(selected: model.customAspect != nil, outlined: true)).disabled(custom == nil)
                }
            }
        }
        Panel("Turn", changed: s.straighten != 0 || s.quarterTurns != 0 || s.flipped, onReset: {
            while model.settings.quarterTurns != 0 { model.rotate(clockwise: true) }
            if model.settings.flipped { model.settings.flip() }
            model.settings.straighten = 0
        }) {
            AdjustSlider(name: "Straighten", value: $model.settings.straighten, range: -45...45, decimals: 1)
            HStack {
                IconButton("rotate.left", "Rotate left (⌘[)") { model.rotate(clockwise: false) }
                IconButton("rotate.right", "Rotate right (⌘])") { model.rotate(clockwise: true) }
                IconButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip left to right") { model.settings.flip() }
            }
        }
        Panel("Distort", changed: s.distortion != Distortion(), onReset: { model.settings.distortion = Distortion() }) {
            AdjustSlider(name: "Tilt up or down", value: $model.settings.distortion.vertical)
            AdjustSlider(name: "Tilt left or right", value: $model.settings.distortion.horizontal)
            AdjustSlider(name: "Stretch", value: $model.settings.distortion.stretch)
            AdjustSlider(name: "Pinch or bulge", value: $model.settings.distortion.bulge)
            AdjustSlider(name: "Swirl", value: $model.settings.distortion.swirl)
        }
        Panel("Shape", changed: s.shape != .rectangle, onReset: { model.settings.shape = .rectangle }) {
            tiles(3) {
                ForEach(CropShape.allCases) { shape in
                    Tile(name: shape.rawValue, selected: s.shape == shape) { model.settings.shape = shape } icon: {
                        Path(shape.path(in: CGRect(x: 0, y: 0, width: 26, height: 18))).stroke(lineWidth: 1.4).frame(width: 26, height: 18)
                    }
                    .uiCheck("shape " + shape.rawValue)
                }
            }
            if s.shape != .rectangle {
                Text("Outside the shape is see-through in PNG files and white in others.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func icon(_ a: AspectPreset) -> some View {
        switch a {
        case .original: Image(systemName: "photo").font(Theme.font(14))
        case .free: RoundedRectangle(cornerRadius: 2).stroke(style: StrokeStyle(lineWidth: 1.3, dash: [3, 2])).frame(width: 24, height: 17)
        default:
            let r = a.ratio ?? 1, w = min(28, 18 * r)
            RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 1.3).frame(width: w, height: w / r)
        }
    }
    private func number(_ text: Binding<String>, _ prompt: String) -> some View {
        TextField(prompt, text: text).textFieldStyle(.plain).multilineTextAlignment(.center).font(Theme.font(12)).frame(width: 46 * Platform.type, height: Platform.isTouch ? 38 : 26)
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line) }.onSubmit(useCustom)
            #if os(macOS)
            .onExitCommand(perform: stopTyping)
            #else
            .keyboardType(.numbersAndPunctuation).submitLabel(.done)
            #endif
    }
    private func stopTyping() {
        #if os(macOS)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
    private var custom: Double? {
        guard let w = Double(across.replacingOccurrences(of: ",", with: ".")), let h = Double(down.replacingOccurrences(of: ",", with: ".")), w > 0, h > 0 else { return nil }
        return w / h
    }
    private func useCustom() { if let custom { model.chooseCustom(custom); stopTyping() } }
}

// MARK: Masks

extension Mask.Kind {
    var icon: String {
        switch self {
        case .subject: return "person.crop.rectangle"
        case .brush: return "paintbrush.pointed"
        case .linear: return "square.tophalf.filled"
        case .radial: return "circle.dotted.circle"
        case .brightness: return "sun.max"
        case .color: return "eyedropper"
        }
    }
    var hint: String {
        switch self {
        case .subject: return "People, animals and other main subjects"
        case .brush: return "Paint over the part to change"
        case .linear: return "Fades from one side, good for skies"
        case .radial: return "An oval that fades at its edge"
        case .brightness: return "Only the bright or the dark parts"
        case .color: return "Everything close to a color you pick"
        }
    }
}

struct MaskPanel: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        ToolHeader(title: "Masks", hint: "Change one part of the photo and leave the rest alone.")
        Panel("Add a mask", changed: false, onReset: {}) {
            tiles(3) {
                ForEach(Mask.Kind.allCases) { k in
                    Tile(name: k.name) { model.add(k) } icon: { Image(systemName: k.icon).font(Theme.font(15)) }.help(k.hint).uiCheck("add " + k.name)
                }
            }
        }
        if !model.settings.masks.isEmpty {
            Panel("Your masks", changed: false, onReset: {}) {
                VStack(spacing: 2) {
                    ForEach(Array(model.settings.masks.enumerated()), id: \.element.id) { i, m in
                        ItemRow(name: "\(m.kind.name) \(i + 1)", icon: m.kind.icon, isOn: m.isOn, selected: m.id == model.selectedMask,
                                select: { model.selectedMask = m.id; model.painting = m.kind == .brush },
                                toggle: { model.change(mask: m.id) { $0.isOn.toggle() } }, delete: { model.deleteMask(m.id) })
                    }
                }
            }
        }
        if let m = model.currentMask { selection(m); adjustments(m) }
    }

    private func binding<T>(_ key: WritableKeyPath<Mask, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { model.currentMask?[keyPath: key] ?? fallback }, set: { v in model.change { $0[keyPath: key] = v } })
    }

    @ViewBuilder private func selection(_ m: Mask) -> some View {
        Panel("Area", changed: false, onReset: {}) {
            switch m.kind {
            case .subject, .brush: EmptyView()
            case .linear: note("Drag the lines to place the fade. The round handle turns it.")
            case .radial:
                note(Platform.isTouch ? "Drag the handles on the photo to size and turn it." : "Drag the handles to size and turn it. Hold Shift to keep its shape.")
                AdjustSlider(name: "Softness", value: binding(\.area.feather, 50), range: 0...100, neutral: 50)
            case .brightness:
                AdjustSlider(name: "From", value: Binding(get: { m.low }, set: { v in model.change { $0.low = min(v, $0.high - 1) } }), range: 0...100, neutral: 60, track: [.black, .white])
                AdjustSlider(name: "To", value: Binding(get: { m.high }, set: { v in model.change { $0.high = max(v, $0.low + 1) } }), range: 0...100, neutral: 100, track: [.black, .white])
                AdjustSlider(name: "Softness", value: binding(\.area.feather, 30), range: 0...100, neutral: 30)
            case .color:
                HStack(spacing: 10) {
                    if let c = m.color {
                        RoundedRectangle(cornerRadius: 6).fill(Color(.displayP3, red: c[0], green: c[1], blue: c[2])).frame(width: 28, height: 28)
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line) }
                    }
                    Button(m.color == nil ? "\(Platform.click) a color in the photo" : "Pick another color") { model.pickingColor.toggle() }
                        .buttonStyle(QuietButton(selected: model.pickingColor, outlined: true))
                }
                AdjustSlider(name: "Range", value: binding(\.tolerance, 35), range: 0...100, neutral: 35)
            }
            if m.kind != .brush {
                Button { model.painting.toggle() } label: { HStack(spacing: 6) { Image(systemName: "paintbrush.pointed").font(Theme.font(11)); Text("Touch up with the brush") } }
                    .buttonStyle(QuietButton(selected: model.painting, outlined: true)).help("Paint to add to this mask, or erase from it")
            }
            if model.painting || m.kind == .brush {
                Choices(options: [("Paint", false), ("Erase", true)], selection: $model.brush.erase)
                AdjustSlider(name: "Brush size", value: Binding(get: { (model.brush.radius / 0.25).squareRoot() * 100 }, set: { model.brush.radius = max(pow($0 / 100, 2) * 0.25, 0.001) }),
                             range: 2...100, neutral: 40)
                AdjustSlider(name: "Brush softness", value: $model.brush.softness, range: 0...100, neutral: 60)
                note(Platform.isTouch ? "Paint with one finger. Use two to zoom and move around." : "[ and ] change the size. Hold Space to move around.")
            }
            Toggle("Invert", isOn: binding(\.inverted, false)).help("Swap what is inside and outside the mask").uiCheck("invert")
            Toggle("Show in red", isOn: $model.showMask).help("Show the masked area while adjusting (O)")
        }
        .toggleStyle(CheckStyle())
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.font(11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func adjustments(_ m: Mask) -> some View {
        Panel("Adjust this area", changed: m.adjust != LocalAdjustments(), onReset: { model.change { $0.adjust = LocalAdjustments() } }) {
            AdjustSlider(name: "Exposure", value: binding(\.adjust.exposure, 0), range: -4...4, decimals: 2, id: "mask Exposure")
            AdjustSlider(name: "Contrast", value: binding(\.adjust.contrast, 0), id: "mask Contrast")
            AdjustSlider(name: "Highlights", value: binding(\.adjust.highlights, 0), id: "mask Highlights")
            AdjustSlider(name: "Shadows", value: binding(\.adjust.shadows, 0), id: "mask Shadows")
            AdjustSlider(name: "Temperature", value: binding(\.adjust.temperature, 0), track: Tracks.temperature, id: "mask Temperature")
            AdjustSlider(name: "Tint", value: binding(\.adjust.tint, 0), track: Tracks.tint, id: "mask Tint")
            AdjustSlider(name: "Saturation", value: binding(\.adjust.saturation, 0), id: "mask Saturation")
            AdjustSlider(name: "Clarity", value: binding(\.adjust.clarity, 0), id: "mask Clarity")
            AdjustSlider(name: "Blur", value: binding(\.adjust.blur, 0), range: 0...100, id: "mask Blur")
        }
    }
}

enum Tracks {
    static let temperature = [Color(red: 0.4, green: 0.6, blue: 0.9), Color(white: 0.75), Color(red: 0.95, green: 0.65, blue: 0.3)]
    static let tint = [Color(red: 0.4, green: 0.75, blue: 0.45), Color(white: 0.75), Color(red: 0.85, green: 0.45, blue: 0.7)]
}

/// One mask or blur in its list.
struct ItemRow: View {
    let name: String, icon: String, isOn: Bool, selected: Bool
    let select: () -> Void, toggle: () -> Void, delete: () -> Void
    var body: some View {
        HStack(spacing: 2) {
            Button(action: select) {
                HStack(spacing: 8) { Image(systemName: icon).font(Theme.font(12)).frame(width: 18); Text(name).font(Theme.font(12.5, selected ? .medium : .regular)); Spacer() }
                    .foregroundStyle(selected ? Theme.accent : Theme.ink).opacity(isOn ? 1 : 0.45).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            IconButton(isOn ? "eye" : "eye.slash", isOn ? "Turn off" : "Turn on", action: toggle)
            IconButton("trash", "Delete (⌫)", action: delete)
        }
        .padding(.leading, 8).frame(height: Platform.isTouch ? 42 : 32)
        .background(selected ? Theme.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: Blurs

extension Blur.Kind {
    var icon: String {
        switch self {
        case .radial: return "circle.circle"
        case .tiltShift: return "rectangle.split.1x2"
        case .background: return "person.and.background.dotted"
        case .motion: return "wind"
        case .spin: return "arrow.clockwise.circle"
        case .zoom: return "rays"
        case .soft: return "drop.halffull"
        }
    }
    var hint: String {
        switch self {
        case .radial: return "Sharp inside an oval you place, soft around it."
        case .tiltShift: return "A sharp strip with soft areas on both sides. Makes scenes look like miniatures."
        case .background: return "Keeps the subject sharp and softens what is behind it."
        case .motion: return "Smears the photo in one direction, as if the camera moved."
        case .spin: return "Turns around a point. Drag the point on the photo."
        case .zoom: return "Rushes out from a point. Drag the point on the photo."
        case .soft: return "Softens the whole photo evenly."
        }
    }
}

struct BlurPanel: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        ToolHeader(title: "Blur", hint: "Add one or more blurs. To blur a painted area, use a mask.")
        Panel("Add a blur", changed: false, onReset: {}) {
            tiles(4) {
                ForEach(Blur.Kind.allCases) { k in
                    Tile(name: k.name) { model.add(k) } icon: { Image(systemName: k.icon).font(Theme.font(15)) }.help(k.hint).uiCheck("add " + k.name)
                }
            }
        }
        if !model.settings.blurs.isEmpty {
            Panel("Your blurs", changed: false, onReset: {}) {
                VStack(spacing: 2) {
                    ForEach(Array(model.settings.blurs.enumerated()), id: \.element.id) { i, b in
                        ItemRow(name: "\(b.kind.name) \(i + 1)", icon: b.kind.icon, isOn: b.isOn, selected: b.id == model.selectedBlur,
                                select: { model.selectedBlur = b.id }, toggle: { model.changeBlur(b.id) { $0.isOn.toggle() } }, delete: { model.deleteBlur(b.id) })
                    }
                }
            }
        }
        if let b = model.currentBlur {
            Panel(b.kind.name, changed: false, onReset: {}) {
                Text(b.kind.hint).font(Theme.font(11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                AdjustSlider(name: "Amount", value: binding(\.amount, 40), range: 0...100, neutral: 40)
                if b.kind == .radial || b.kind == .tiltShift { AdjustSlider(name: "Softness of the edge", value: binding(\.area.feather, 50), range: 0...100, neutral: 50) }
                if b.kind == .motion { AdjustSlider(name: "Direction", value: binding(\.area.angle, 0), range: -180...180) }
            }
        }
    }

    private func binding<T>(_ key: WritableKeyPath<Blur, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { model.currentBlur?[keyPath: key] ?? fallback }, set: { v in model.changeBlur { $0[keyPath: key] = v } })
    }
}
