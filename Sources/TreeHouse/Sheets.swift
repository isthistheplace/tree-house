import PhotoCore
import SwiftUI

struct ExportSheet: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportOptions") private var stored = Data()
    @State private var options = ExportOptions()
    @State private var preview: CGImage?

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Theme.canvas // so white frames can be seen
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        .shadow(color: .black.opacity(0.16), radius: 7, y: 3).padding(26)
                }
            }
            .frame(width: 440)
            VStack(alignment: .leading, spacing: 0) {
                Text("Export photo").font(Theme.font(17, .semibold)).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { ExportChoices(options: $options) }
                        .padding(.horizontal, 24).padding(.bottom, 18)
                }
                Theme.line.frame(height: 1)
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
                .padding(.horizontal, 24).padding(.vertical, 14)
            }
            .toggleStyle(CheckStyle())
            .frame(width: 380)
        }
        .frame(height: 660)
        .onAppear {
            model.tool = .none
            if let o = try? JSONDecoder().decode(ExportOptions.self, from: stored) { options = o }
            options.frame.caption = "" // captions belong to one photo
            if let style = UICheck.exportStyle { options.frame = UICheck.exportFrame; options.frame.style = style }
        }
        .task(id: options.frame) {
            // Wait for a pause in dragging or typing.
            if preview != nil { try? await Task.sleep(nanoseconds: 60_000_000) }
            if !Task.isCancelled, let image = await model.framedPreview(options.frame) { preview = image }
        }
    }
}
