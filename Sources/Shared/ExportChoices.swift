import PhotoCore
import SwiftUI

struct LineField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        TextField(prompt, text: $text).textFieldStyle(.plain).font(Theme.font(14))
            .padding(.horizontal, 10).frame(height: Platform.isTouch ? 42 : 32)
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line) }
    }
}

/// Everything that can be chosen about an export.
struct ExportChoices: View {
    @EnvironmentObject var model: EditorModel
    @Binding var options: ExportOptions

    var body: some View { frameChoices; line; textChoices; line; fileChoices }

    private var line: some View { Theme.line.frame(height: 1) }

    @ViewBuilder private var frameChoices: some View {
        field("Frame") { Choices(options: FrameOptions.Style.allCases.map { ($0.rawValue, $0) }, selection: $options.frame.style) }
        if options.frame.style != .none {
            field("Frame color") { Choices(options: FrameOptions.Paper.allCases.map { ($0.rawValue, $0) }, selection: $options.frame.paper) }
            AdjustSlider(name: "Frame width", value: $options.frame.width, range: 1...20, neutral: 6, decimals: 1)
            if options.frame.style == .polaroid { LineField(prompt: "Add a caption", text: $options.frame.caption) }
        }
    }

    private var shot: ShotDetails { model.source?.shot ?? ShotDetails() }
    private var writesText: Bool {
        let f = options.frame
        return f.watermark.isOn || (f.details.isOn && !shot.isEmpty) || (f.style == .polaroid && !f.caption.isEmpty)
    }

    @ViewBuilder private var textChoices: some View {
        Toggle("Watermark", isOn: $options.frame.watermark.isOn)
        if options.frame.watermark.isOn {
            VStack(alignment: .leading, spacing: 10) {
                LineField(prompt: "Your name or website", text: $options.frame.watermark.text)
                field("Place") { placeMenu($options.frame.watermark.place) }
                AdjustSlider(name: "Size", value: $options.frame.watermark.size, range: 1...20, neutral: 4, decimals: 1)
                AdjustSlider(name: "Opacity", value: $options.frame.watermark.opacity, range: 5...100, neutral: 70)
            }
            .padding(.leading, 24)
        }
        Toggle("Camera settings", isOn: shot.isEmpty ? .constant(false) : $options.frame.details.isOn).disabled(shot.isEmpty)
        if shot.isEmpty {
            Text("This file has no camera settings saved in it.").font(Theme.font(11.5)).foregroundStyle(Theme.muted).padding(.leading, 24)
        } else if options.frame.details.isOn {
            VStack(alignment: .leading, spacing: 10) {
                detail("Focal length, aperture, shutter, ISO", [shot.focalLength, shot.aperture, shot.shutter, shot.iso], $options.frame.details.exposure)
                detail("Camera", [shot.camera], $options.frame.details.camera)
                detail("Lens", [shot.lens], $options.frame.details.lens)
                detail("Date", [shot.date], $options.frame.details.date)
                if options.frame.style == .none { field("Place") { placeMenu($options.frame.details.place) } }
                else { Text("Written on the frame, below the photo.").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
                AdjustSlider(name: "Size", value: $options.frame.details.size, range: 1...8, neutral: 3.2, decimals: 1)
            }
            .padding(.leading, 24)
        }
        if writesText {
            field("Font") {
                HStack(spacing: 8) {
                    FontMenu(family: $options.frame.face.family)
                    Button { options.frame.face.bold.toggle() } label: { Text("B").bold() }.buttonStyle(QuietButton(selected: options.frame.face.bold, outlined: true)).help("Bold").accessibilityLabel("Bold")
                    Button { options.frame.face.italic.toggle() } label: { Text("I").italic() }.buttonStyle(QuietButton(selected: options.frame.face.italic, outlined: true)).help("Italic").accessibilityLabel("Italic")
                }
                Text(sample).font(Font(options.frame.face.font(16))).lineLimit(1).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            }
            if options.frame.watermark.isOn || options.frame.style == .none {
                field("Text on the photo") { Choices(options: [("White", false), ("Black", true)], selection: $options.frame.darkText) }
            }
        }
    }

    private var sample: String {
        let f = options.frame
        return f.watermark.isOn && !f.watermark.text.isEmpty ? f.watermark.text : f.style == .polaroid && !f.caption.isEmpty ? f.caption : "The quick brown fox 1/250"
    }

    @ViewBuilder private func detail(_ name: String, _ values: [String?], _ on: Binding<Bool>) -> some View {
        let known = values.compactMap { $0 }
        if !known.isEmpty { Toggle(isOn: on) { VStack(alignment: .leading, spacing: 1) { Text(name); Text(known.joined(separator: "  ·  ")).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1) } } }
    }

    private func placeMenu(_ place: Binding<FrameOptions.Place>) -> some View {
        DropDown(title: place.wrappedValue.rawValue) { ForEach(FrameOptions.Place.allCases) { p in Button(p.rawValue) { place.wrappedValue = p } } }
    }

    @ViewBuilder private var fileChoices: some View {
        field("Format") { Choices(options: [("JPEG", .jpeg), ("HEIC", .heic), ("PNG", .png), ("TIFF", .tiff)], selection: $options.format) }
        if options.format.hasQuality {
            AdjustSlider(name: "Quality", value: Binding(get: { options.quality * 100 }, set: { options.quality = $0 / 100 }), range: 50...100, neutral: 100)
            if options.format == .jpeg, options.quality < 1 {
                Text("Below 100, JPEG can leave faint bands in smooth, dark areas.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
        }
        HStack(alignment: .top, spacing: 10) {
            field("Size") {
                DropDown(title: sizeName(options.longEdge)) { ForEach([nil, 3840, 2048, 1080] as [Int?], id: \.self) { e in Button(sizeName(e)) { options.longEdge = e } } }
            }
            field("Color") {
                DropDown(title: options.space == .sRGB ? "sRGB" : "Display P3") { ForEach(ExportOptions.Space.allCases) { s in Button(s.rawValue) { options.space = s } } }
            }
        }
        Toggle("Keep camera details in the file", isOn: $options.keepCameraInfo)
        Toggle("Keep GPS location in the file", isOn: $options.keepLocation)
    }

    private func field<C: View>(_ name: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(name).font(Theme.font(13)).foregroundStyle(Theme.muted); content() }
    }

    private func sizeName(_ edge: Int?) -> String { edge.map { "\($0) px long edge" } ?? "Full size" }
}

/// Every typeface on this device, with a few good ones first.
struct FontMenu: View {
    @Binding var family: String?
    #if os(macOS)
    private static let families = NSFontManager.shared.availableFontFamilies
    #else
    private static let families = UIFont.familyNames
    #endif
    private static let installed = families.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    private static let favourites = ["Helvetica Neue", "Avenir Next", "Futura", "Gill Sans", "Didot", "Baskerville", "Georgia", "Times New Roman",
                                     "American Typewriter", "Courier New", "Bradley Hand", "Snell Roundhand"].filter(installed.contains)
    var body: some View {
        DropDown(title: family ?? "SF Pro") {
            Button("SF Pro") { family = nil }
            Button("New York") { family = FrameOptions.Face.newYork }
            ForEach(Self.favourites, id: \.self) { f in Button(f) { family = f } }
            Divider()
            Menu("All fonts") { ForEach(Self.installed, id: \.self) { f in Button(f) { family = f } } }
        }
        .help("Used for the caption, watermark and camera settings")
    }
}
