import PhotoCore
import SwiftUI

/// Photos in progress and saved presets.
struct Sidebar: View {
    @EnvironmentObject var model: EditorModel
    @State private var renaming: Preset?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                TreeMark().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)).frame(width: 30, height: 30)
                Text("Tree House").font(Theme.font(16, .semibold))
            }
            .padding(.horizontal, 16).padding(.top, 44).padding(.bottom, 18)
            .accessibilityElement(children: .combine)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    heading("Photos", add: "Open photos (⌘O)") { model.openPanel() }
                    if model.entries.isEmpty { hint("Photos you edit stay here, so you can come back to them.") }
                    ForEach(model.entries) { photo($0) }

                    heading("Presets", add: "Save these edits as a preset (⇧⌘P)", disabled: model.source == nil) { model.sheet = .savePreset }
                        .padding(.top, 20)
                    if model.presets.isEmpty { hint("Save a look you like, then use it on other photos.") }
                    ForEach(model.presets) { preset($0) }
                }
                .padding(.horizontal, 8).padding(.bottom, 16)
            }
        }
        .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let p = renaming, !name.isEmpty { model.rename(p, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func heading(_ title: String, add: String, disabled: Bool = false, _ action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(Theme.font(11.5, .medium)).foregroundStyle(Theme.muted)
            Spacer()
            Button(action: action) { Image(systemName: "plus").font(.system(size: 12)) }
                .buttonStyle(QuietButton()).disabled(disabled).help(add).accessibilityLabel(add)
        }
        .padding(.leading, 8)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(Theme.font(12)).foregroundStyle(Theme.muted).padding(.horizontal, 8).padding(.vertical, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func photo(_ e: LibraryEntry) -> some View {
        Button { model.open(e) } label: {
            HStack(spacing: 10) {
                Group {
                    if let t = model.thumbnails[e.id] { Image(nsImage: t).resizable().scaledToFill() } else { Theme.wash }
                }
                .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(Theme.font(12.5)).lineLimit(1).truncationMode(.middle)
                    Text((e.settings ?? EditSettings()) == EditSettings() ? "No edits yet" : "Edited")
                        .font(Theme.font(11)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
        }
        .buttonStyle(RowStyle(selected: e.id == model.currentID))
        .uiCheck("photo " + e.name)
        .contextMenu {
            Button("Show in Finder") { if let url = e.locate() { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            Button("Remove from List") { model.remove(e) }
        }
        .help(e.path)
    }

    private func preset(_ p: Preset) -> some View {
        Button { model.apply(p) } label: {
            Text(p.name).font(Theme.font(12.5)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 7)
        }
        .buttonStyle(RowStyle(selected: false))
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
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, selected: selected) }
    private struct Row: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(Theme.wash.opacity(selected || configuration.isPressed ? 1 : hover ? 0.6 : 0), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}
