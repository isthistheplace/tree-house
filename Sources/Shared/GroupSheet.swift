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
            Text(savesPreset ? "Save as preset" : "Copy edits").font(Theme.font(17, .semibold))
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
        .padding(24).frame(width: Platform.isTouch ? nil : 370)
    }
}
