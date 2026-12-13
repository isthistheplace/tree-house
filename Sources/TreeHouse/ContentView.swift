import PhotoCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            PresetSidebar().frame(width: 200)
            Divider()
            CanvasView().frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            InspectorView().frame(width: 300).disabled(model.source == nil)
        }
        .background(Color(white: 0.13))
        .navigationTitle(model.source?.url.lastPathComponent ?? "Safelight")
        .toolbar { toolbar }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .savePreset: GroupSheet(savesPreset: true)
            case .copyChoice: GroupSheet(savesPreset: false)
            case .export: ExportSheet()
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.openPanel() } label: { Label("Open", systemImage: "folder") }.help("Open a photo (⌘O)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            // Each item sets its own disabled state: the toolbar does not refresh a shared one.
            Group {
                Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(!model.canUndo).help("Undo (⌘Z)")
                Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!model.canRedo).help("Redo (⇧⌘Z)")
                Button { model.showOriginal.toggle() } label: {
                    Label("Before", systemImage: model.showOriginal ? "square.split.2x1.fill" : "square.split.2x1")
                }
                    .keyboardShortcut("\\", modifiers: []).disabled(model.source == nil).help("Show the photo before edits (\\)")
                Picker("Zoom", selection: $model.zoom) {
                    Text("Fit").tag(ZoomLevel.fit); Text("100%").tag(ZoomLevel.full); Text("200%").tag(ZoomLevel.double)
                }
                .pickerStyle(.segmented).disabled(model.source == nil || model.tool == .crop).help("Double-click the photo to zoom to a spot")
                Button { model.copyEdits() } label: { Label("Copy Edits", systemImage: "doc.on.doc") }
                    .disabled(model.source == nil).help("Copy edits, except crop (⇧⌘C)")
                Button { model.pasteEdits() } label: { Label("Paste Edits", systemImage: "doc.on.clipboard") }
                    .disabled(model.source == nil || !model.canPaste).help("Paste edits onto this photo (⇧⌘V)")
                Button { model.sheet = .export } label: {
                    Label("Export", systemImage: "square.and.arrow.down").labelStyle(.titleAndIcon)
                }
                .disabled(model.source == nil || model.isExporting).help("Save the finished photo (⌘E)")
            }
        }
    }
}
