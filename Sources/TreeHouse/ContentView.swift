import PhotoCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: 216)
            line
            VStack(spacing: 0) {
                TopBar()
                CanvasView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            line
            InspectorView().frame(width: 296)
        }
        .background(Theme.background)
        .foregroundStyle(Theme.ink)
        .font(Theme.font(13))
        .ignoresSafeArea(edges: .top)
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .savePreset: GroupSheet(savesPreset: true)
                case .copyChoice: GroupSheet(savesPreset: false)
                case .export: ExportSheet()
                }
            }
            .background(Theme.background).foregroundStyle(Theme.ink).font(Theme.font(13))
        }
        .alert("That didn’t work", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private var line: some View { Theme.line.frame(width: 1) }
}

/// Photo name, zoom and the main actions.
struct TopBar: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 4) {
            if let source = model.source {
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.url.lastPathComponent).font(Theme.font(14, .medium)).lineLimit(1).truncationMode(.middle)
                    Text(model.hasUnsavedChange ? "Saving…" : "Saved").font(Theme.font(11)).foregroundStyle(Theme.muted)
                        .help("Edits save by themselves as you work")
                }
            }
            Spacer(minLength: 12)
            Group {
                icon("minus", "Zoom out (⌘−)") { model.zoomOut() }.disabled(model.zoom == .fit)
                Button(zoomText) { model.toggleZoom() }.buttonStyle(QuietButton()).monospacedDigit()
                    .help("Switch between fitting the window and actual size").frame(minWidth: 54)
                icon("plus", "Zoom in (⌘+)") { model.zoomIn() }
            }
            .disabled(model.source == nil || model.tool == .crop)
            Spacer().frame(width: 10)
            Group {
                icon("arrow.uturn.backward", "Undo (⌘Z)") { model.undo() }.disabled(!model.canUndo)
                icon("arrow.uturn.forward", "Redo (⇧⌘Z)") { model.redo() }.disabled(!model.canRedo)
                Button("Before") { model.showOriginal.toggle() }.buttonStyle(QuietButton(selected: model.showOriginal))
                    .keyboardShortcut("\\", modifiers: []).help("Show the photo before edits (\\)").uiCheck("before")
                Button("Copy") { model.copyEdits() }.buttonStyle(QuietButton())
                    .help("Copy these edits, except crop (⇧⌘C)").uiCheck("copy")
                Button("Paste") { model.pasteEdits() }.buttonStyle(QuietButton()).disabled(!model.canPaste)
                    .help("Paste edits onto this photo (⇧⌘V)").uiCheck("paste")
                Button("Export") { model.sheet = .export }.buttonStyle(MainButton()).disabled(model.isExporting)
                    .help("Save the finished photo (⌘E)").padding(.leading, 6).uiCheck("export")
            }
            .disabled(model.source == nil)
        }
        .padding(.horizontal, 16).frame(height: 56)
    }

    private var zoomText: String { model.source == nil ? "–" : "\(Int((model.effectiveZoom * 100).rounded()))%" }

    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 12.5)) }
            .buttonStyle(QuietButton()).help(help).accessibilityLabel(help)
    }
}
