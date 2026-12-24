import PhotoCore
import SwiftUI
import UIKit

struct ExportRequest { let options: ExportOptions, savesToPhotos: Bool }

struct PhoneExportSheet: View {
    let choose: (ExportRequest) -> Void
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportOptions") private var stored = Data()
    @State private var options = ExportOptions()
    @State private var preview: CGImage?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Export photo").font(Theme.font(15, .semibold))
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(QuietButton())
            }
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 56)
            ZStack {
                Theme.canvas // so white frames can be seen
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit().shadow(color: .black.opacity(0.16), radius: 7, y: 3).padding(16)
                }
            }
            .frame(height: 230)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { ExportChoices(options: $options) }.padding(18)
            }
            .toggleStyle(CheckStyle())
            .scrollDismissesKeyboard(.interactively)
            Theme.line.frame(height: 1)
            HStack(spacing: 10) {
                Button { finish(savesToPhotos: false) } label: { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(QuietButton(outlined: true))
                Button { finish(savesToPhotos: true) } label: { Text("Save to Photos").frame(maxWidth: .infinity) }.buttonStyle(MainButton())
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .onAppear {
            if let o = try? JSONDecoder().decode(ExportOptions.self, from: stored) { options = o }
            options.frame.caption = "" // captions belong to one photo
        }
        .task(id: options.frame) {
            // Wait for a pause in dragging or typing.
            if preview != nil { try? await Task.sleep(nanoseconds: 60_000_000) }
            if !Task.isCancelled, let image = await model.framedPreview(options.frame) { preview = image }
        }
    }

    private func finish(savesToPhotos: Bool) {
        stored = (try? JSONEncoder().encode(options)) ?? Data()
        choose(ExportRequest(options: options, savesToPhotos: savesToPhotos))
        dismiss()
    }
}

struct PresetsSheet: View {
    let saveNew: () -> Void
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: Preset?
    @State private var deleting: Preset?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Presets").font(Theme.font(15, .semibold))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(QuietButton())
            }
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 56)
            Theme.line.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if model.presets.isEmpty {
                        Text("Save a look you like, then use it on other photos.").foregroundStyle(Theme.muted).padding(.vertical, 8)
                    }
                    ForEach(model.presets) { row($0) }
                    Button("Save these edits as a preset", action: saveNew).buttonStyle(QuietButton(outlined: true)).padding(.top, 10)
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .presentationDetents([.medium, .large])
        .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { model.rename(p, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this preset?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { p in
            Button("Delete “\(p.name)”", role: .destructive) { model.delete(p) }
        }
    }

    private func row(_ p: Preset) -> some View {
        HStack(spacing: 0) {
            Button { model.apply(p); dismiss() } label: {
                Text(p.name).font(Theme.font(13)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button("Update with current edits") { model.updateFromCurrent(p) }
                Button("Rename…") { newName = p.name; renaming = p }
                Button("Delete…", role: .destructive) { deleting = p }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(QuietButton()).accessibilityLabel("Change \(p.name)")
        }
    }
}

/// The system's own share sheet. It has to be presented by itself: inside another sheet it can stay blank.
@MainActor enum ShareSheet {
    static func show(_ file: URL) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState != .background }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        top.present(UIActivityViewController(activityItems: [file], applicationActivities: nil), animated: true)
    }
}
