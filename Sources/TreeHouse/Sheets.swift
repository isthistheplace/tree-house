import PhotoCore
import SwiftUI

/// Chooses which edits to copy or to save as a preset.
struct GroupSheet: View {
    let savesPreset: Bool
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var groups = SettingsGroup.defaults

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(savesPreset ? "Save as preset" : "Copy edits").font(Theme.font(20))
            if savesPreset { LineField(prompt: "Name this look", text: $name) }
            VStack(alignment: .leading, spacing: 9) {
                ForEach(SettingsGroup.allCases) { g in
                    Toggle(g.label, isOn: Binding(get: { groups.contains(g) }, set: { if $0 { groups.insert(g) } else { groups.remove(g) } }))
                }
            }
            .toggleStyle(CheckStyle())
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(savesPreset ? "Save" : "Copy") {
                    if savesPreset { model.savePreset(name: trimmed, groups: groups) } else { model.copyEdits(groups: groups) }
                    dismiss()
                }
                .buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
                .disabled(groups.isEmpty || (savesPreset && trimmed.isEmpty))
            }
        }
        .padding(24).frame(width: 370)
    }
}

struct LineField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        TextField(prompt, text: $text).textFieldStyle(.plain).font(Theme.font(14))
            .padding(.horizontal, 10).frame(height: 32)
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line) }
    }
}

struct ExportSheet: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportOptions") private var stored = Data()
    @State private var options = ExportOptions()
    @State private var preview: CGImage?

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color(white: 0.955) // so white frames can be seen
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        .shadow(color: .black.opacity(0.16), radius: 7, y: 3).padding(26)
                }
            }
            .frame(width: 400)
            VStack(alignment: .leading, spacing: 14) {
                Text("Export photo").font(Theme.font(20))
                field("Frame") {
                    Choices(options: FrameOptions.Style.allCases.map { ($0.rawValue, $0) }, selection: $options.frame.style)
                }
                if options.frame.style != .none {
                    field("Frame color") {
                        Choices(options: FrameOptions.Paper.allCases.map { ($0.rawValue, $0) }, selection: $options.frame.paper)
                    }
                    AdjustSlider(name: "Frame width", value: $options.frame.width, range: 1...20, neutral: 6, decimals: 1)
                    if options.frame.style == .polaroid { LineField(prompt: "Add a caption", text: $options.frame.caption) }
                }
                Theme.line.frame(height: 1)
                field("Format") {
                    Choices(options: [("JPEG", .jpeg), ("HEIC", .heic), ("PNG", .png), ("TIFF", .tiff)], selection: $options.format)
                }
                if options.format.hasQuality {
                    AdjustSlider(name: "Quality", value: Binding(get: { options.quality * 100 }, set: { options.quality = $0 / 100 }),
                                 range: 50...100, neutral: 100)
                    if options.format == .jpeg, options.quality < 1 {
                        Text("Below 100, JPEG can leave faint bands in smooth, dark areas.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    field("Size") {
                        DropDown(title: sizeName(options.longEdge)) {
                            ForEach([nil, 3840, 2048, 1080] as [Int?], id: \.self) { e in Button(sizeName(e)) { options.longEdge = e } }
                        }
                    }
                    field("Color") {
                        DropDown(title: options.space == .sRGB ? "sRGB" : "Display P3") {
                            ForEach(ExportOptions.Space.allCases) { s in Button(s.rawValue) { options.space = s } }
                        }
                    }
                }
                Toggle("Keep camera details", isOn: $options.keepCameraInfo)
                Toggle("Keep GPS location", isOn: $options.keepLocation)
                Spacer(minLength: 4)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                    Button("Choose where to save") {
                        stored = (try? JSONEncoder().encode(options)) ?? Data()
                        dismiss()
                        let o = options
                        // Let the sheet close before the save panel opens.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.exportWithPanel(o) }
                    }
                    .buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
                }
            }
            .toggleStyle(CheckStyle())
            .padding(24).frame(width: 370)
        }
        .frame(height: 620)
        .onAppear {
            if model.tool == .crop { model.tool = .none }
            if let o = try? JSONDecoder().decode(ExportOptions.self, from: stored) { options = o }
            options.frame.caption = "" // captions belong to one photo
            if let style = UICheck.exportStyle { options.frame.style = style; options.frame.paper = .cream; options.frame.caption = "By the lake" }
        }
        .task(id: options.frame) {
            // Wait for a pause in dragging or typing.
            if preview != nil { try? await Task.sleep(nanoseconds: 60_000_000) }
            if !Task.isCancelled, let image = await model.framedPreview(options.frame) { preview = image }
        }
    }

    private func field<C: View>(_ name: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(name).font(Theme.font(13)).foregroundStyle(Theme.muted); content() }
    }

    private func sizeName(_ edge: Int?) -> String { edge.map { "\($0) px long edge" } ?? "Full size" }
}
