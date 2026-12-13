import PhotoCore
import SwiftUI

struct PresetSidebar: View {
    @EnvironmentObject var model: EditorModel
    @State private var renaming: Preset?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Presets").font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button { model.sheet = .savePreset } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).disabled(model.source == nil).help("Save the current edits as a preset (⇧⌘P)")
                    .accessibilityLabel("Save as preset")
            }
            .padding(14)
            Divider()
            if model.presets.isEmpty {
                Text("Edit a photo, then press + to save its look and use it on other photos.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(14)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 2) { ForEach(model.presets) { row($0) } }.padding(8)
                }
            }
        }
        .alert("Rename Preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let p = renaming, !name.isEmpty { model.rename(p, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(_ p: Preset) -> some View {
        Button { model.apply(p) } label: {
            Text(p.name).lineLimit(1).font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .disabled(model.source == nil)
        .help("Click to apply. Right-click for more.")
        .contextMenu {
            Button("Apply") { model.apply(p) }.disabled(model.source == nil)
            Button("Update with Current Edits") { model.updateFromCurrent(p) }.disabled(model.source == nil)
            Button("Rename…") { newName = p.name; renaming = p }
            Divider()
            Button("Move to Trash", role: .destructive) { model.delete(p) }
        }
    }
}

private struct RowStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.16 : hover ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 5))
            .onHover { hover = $0 }
    }
}

/// Chooses which edits to copy or to save as a preset.
struct GroupSheet: View {
    let savesPreset: Bool
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var groups = SettingsGroup.defaults

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(savesPreset ? "Save as Preset" : "Copy Edits").font(.headline)
            if savesPreset { TextField("Preset name", text: $name).textFieldStyle(.roundedBorder) }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(SettingsGroup.allCases) { g in
                    Toggle(g.label, isOn: Binding(get: { groups.contains(g) }, set: { if $0 { groups.insert(g) } else { groups.remove(g) } }))
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(savesPreset ? "Save" : "Copy") {
                    if savesPreset { model.savePreset(name: trimmed, groups: groups) } else { model.copyEdits(groups: groups) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(groups.isEmpty || (savesPreset && trimmed.isEmpty))
            }
        }
        .padding(20).frame(width: 360)
    }
}

struct ExportSheet: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportOptions") private var stored = Data()
    @State private var options = ExportOptions()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Photo").font(.headline)
            Form {
                Picker("Format", selection: $options.format) { ForEach(ExportOptions.Format.allCases) { Text($0.rawValue).tag($0) } }
                if options.format.hasQuality {
                    LabeledContent("Quality") {
                        HStack {
                            Slider(value: $options.quality, in: 0.5...1)
                            Text("\(Int((options.quality * 100).rounded()))").monospacedDigit().frame(width: 30, alignment: .trailing)
                        }
                    }
                }
                Picker("Size", selection: $options.longEdge) {
                    Text("Full size (\(Int(model.outputSize.width)) × \(Int(model.outputSize.height)))").tag(Int?.none)
                    ForEach([3840, 2048, 1080], id: \.self) { Text("\(String($0)) px long edge").tag(Int?.some($0)) }
                }
                Picker("Color", selection: $options.space) { ForEach(ExportOptions.Space.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("Keep camera details", isOn: $options.keepCameraInfo)
                Toggle("Keep GPS location", isOn: $options.keepLocation)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose Where to Save…") {
                    stored = (try? JSONEncoder().encode(options)) ?? Data()
                    dismiss()
                    let o = options
                    // Let the sheet close before the save panel opens.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.exportWithPanel(o) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 420)
        .onAppear {
            if model.tool == .crop { model.tool = .none }
            if let o = try? JSONDecoder().decode(ExportOptions.self, from: stored) { options = o }
        }
    }
}
