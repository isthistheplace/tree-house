import PhotoCore
import Photos
import SwiftUI

enum PhoneSheet: Identifiable {
    case presets, savePreset, copyChoice, guides, export
    var id: String {
        switch self {
        case .presets: return "presets"
        case .savePreset: return "savePreset"
        case .copyChoice: return "copyChoice"
        case .guides: return "guides"
        case .export: return "export"
        }
    }
}

/// The photo on top, and below it the settings of one tool at a time.
struct EditorScreen: View {
    @EnvironmentObject var model: EditorModel
    @State private var sheet: PhoneSheet?
    @State private var chosen: [Tool: String] = [:]
    @State private var names: [PanelName] = []
    @State private var pending: ExportRequest?
    @State private var closing = false

    /// Picking a neutral grey is part of the normal edits.
    private var tool: Tool { model.tool == .whiteBalance ? .none : model.tool }
    private var shown: String? {
        if let c = chosen[tool], names.contains(where: { $0.title == c }) { return c }
        return names.first?.title
    }
    /// These are dragged up and down, so they are shown whole and the list must not scroll.
    private var isTall: Bool { shown == "Tone curve" || shown == "Color wheels" }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Theme.line.frame(height: 1)
            PhoneCanvas()
            Theme.line.frame(height: 1)
            Group { panelNames; settings; toolBar }
                .disabled(model.source == nil).opacity(model.source == nil ? 0.45 : 1)
        }
        .onChange(of: model.selectedMask) { old, _ in
            guard let m = model.currentMask, old == nil || model.settings.masks.contains(where: { $0.id == old }) else { return }
            chosen[.mask] = m.kind == .linear || m.kind == .radial || m.kind == .subject ? "Adjust this area" : "Area"
        }
        .onChange(of: model.selectedBlur) { old, _ in
            guard let b = model.currentBlur, old == nil || model.settings.blurs.contains(where: { $0.id == old }) else { return }
            chosen[.blur] = b.kind.name
        }
        .sheet(item: $sheet, onDismiss: export) { sheet in
            content(of: sheet).background(Theme.background).foregroundStyle(Theme.ink).font(Theme.font(12.5)).tint(Theme.accent)
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 0) {
            IconButton("chevron.left", "Back to all photos", action: close)
            IconButton("arrow.uturn.backward", "Undo") { model.undo() }.disabled(!model.canUndo)
            IconButton("arrow.uturn.forward", "Redo") { model.redo() }.disabled(!model.canRedo)
            Spacer(minLength: 8)
            Group {
                IconButton("circle.lefthalf.filled", "Show the photo before edits", selected: model.showOriginal) { model.showOriginal.toggle() }
                    .disabled(model.tool == .crop)
                Menu {
                    Button("Copy edits", systemImage: "doc.on.doc") { model.copyEdits() }
                    Button("Copy some edits…", systemImage: "checklist") { sheet = .copyChoice }
                    Button("Paste edits", systemImage: "doc.on.clipboard") { model.pasteEdits() }.disabled(!model.canPaste)
                    Divider()
                    Button("Presets…", systemImage: "wand.and.stars") { sheet = .presets }
                    Button("Grid and rulers…", systemImage: "grid") { sheet = .guides }
                    Divider()
                    Button("Reset all edits", systemImage: "arrow.counterclockwise", role: .destructive) { model.resetAll() }.disabled(model.settings == EditSettings())
                } label: { Image(systemName: "ellipsis.circle").font(Theme.font(14)) }
                    .menuStyle(.button).buttonStyle(QuietButton()).accessibilityLabel("More")
                Button("Export") { model.tool = .none; sheet = .export }.buttonStyle(MainButton()).disabled(model.isExporting).padding(.leading, 6)
            }
            .disabled(model.source == nil)
        }
        .padding(.leading, 6).padding(.trailing, 14).frame(height: 52)
    }

    private var panelNames: some View {
        ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(names, id: \.title) { n in
                        Button { chosen[tool] = n.title } label: {
                            HStack(spacing: 5) { Text(n.title); if n.changed { Circle().fill(Theme.accent).frame(width: 5, height: 5) } }
                        }
                        .buttonStyle(QuietButton(selected: n.title == shown))
                        .accessibilityAddTraits(n.title == shown ? .isSelected : [])
                        .accessibilityValue(n.changed ? "Changed" : "")
                    }
                }
                .padding(.horizontal, 9)
            }
            // Keeps the chosen name in sight, also after coming back from another tool.
            .onChange(of: [shown ?? ""] + names.map(\.title)) { withAnimation(.easeOut(duration: 0.2)) { row.scrollTo(shown ?? "", anchor: .center) } }
        }
        .frame(height: 48)
    }

    private var settings: some View {
        ScrollViewReader { list in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 4).id("top")
                    ToolSettings()
                    if tool == .none {
                        Panel("Histogram", changed: false, onReset: {}) { HistogramView(histogram: model.rendered?.histogram ?? Histogram()) }
                    }
                }
                .padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(isTall)
            .onChange(of: shown) { list.scrollTo("top", anchor: .top) }
        }
        .environment(\.shownPanel, shown)
        .onPreferenceChange(PanelNames.self) { [$names] in $names.wrappedValue = $0 }
        .frame(height: isTall ? 296 : 226)
    }

    private var toolBar: some View {
        HStack(spacing: 0) {
            tab("Edit", "slider.horizontal.3", .none)
            tab("Crop", "crop.rotate", .crop, changed: model.settings != model.settings.applying(EditSettings(), groups: [.geometry], for: nil))
            tab("Masks", "circle.dashed.inset.filled", .mask, changed: !model.settings.masks.isEmpty)
            tab("Blur", "aqi.medium", .blur, changed: !model.settings.blurs.isEmpty)
        }
        .frame(height: 54)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func tab(_ name: String, _ icon: String, _ t: Tool, changed: Bool = false) -> some View {
        Button { model.tool = t } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18)).frame(height: 22)
                Text(name).font(Theme.font(9.5, tool == t ? .semibold : .regular))
            }
            .foregroundStyle(tool == t ? Theme.accent : Theme.muted)
            .overlay(alignment: .topTrailing) { if changed { Circle().fill(Theme.accent).frame(width: 5, height: 5).offset(x: 6) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tool == t ? .isSelected : [])
    }

    // MARK: Leaving

    /// Draws the finished photo once more, so the list shows it as it is now.
    private func close() {
        guard !closing else { return }
        closing = true
        model.tool = .none
        model.showOriginal = false
        model.viewport.reset()
        model.requestRender()
        model.commit()
        Task {
            for _ in 0..<50 where model.isRendering { try? await Task.sleep(nanoseconds: 20_000_000) }
            model.close()
            closing = false
        }
    }

    // MARK: Sheets and export

    @ViewBuilder private func content(of which: PhoneSheet) -> some View {
        switch which {
        case .presets: PresetsSheet { sheet = .savePreset }
        case .savePreset: ScrollView { GroupSheet(savesPreset: true) }
        case .copyChoice: ScrollView { GroupSheet(savesPreset: false) }
        case .guides: ScrollView { GuideOptions() }.presentationDetents([.medium, .large])
        case .export: PhoneExportSheet { pending = $0 }
        }
    }

    /// Runs after the export sheet has closed, so progress and problems can be seen.
    private func export() {
        guard let request = pending, let source = model.source else { return }
        pending = nil
        let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent("Export")
        try? files.removeItem(at: folder)
        do { try files.createDirectory(at: folder, withIntermediateDirectories: true) } catch { model.errorMessage = error.localizedDescription; return }
        let name = source.url.deletingPathExtension().lastPathComponent + "-edited." + request.options.format.fileExtension
        let file = folder.appendingPathComponent(name)
        model.export(request.options, to: file) {
            guard request.savesToPhotos else { ShareSheet.show(file); return }
            Task {
                do { try await PhotoLibrary.save(file); model.show("Saved to Photos") }
                catch { model.errorMessage = error.localizedDescription }
                try? files.removeItem(at: folder)
            }
        }
    }
}

/// Kept off the main thread, where the photo library calls back.
private enum PhotoLibrary {
    struct NotAllowed: LocalizedError {
        var errorDescription: String? { "Tree House may not add to your photos. You can allow it in Settings › Apps › Tree House, or use Share instead." }
    }
    static func save(_ file: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw NotAllowed() }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: nil)
        }
    }
}
