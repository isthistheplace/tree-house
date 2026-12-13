import PhotoCore
import SwiftUI

/// Photos on the left, the photo in the middle, and the tools with their settings on the right.
struct ContentView: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            if model.showsSidebar { Sidebar().frame(width: 208).background(Theme.background).zIndex(1); line }
            VStack(spacing: 0) {
                TopBar().background(Theme.background).zIndex(1)
                Theme.line.frame(height: 1)
                CanvasView().frame(maxWidth: .infinity, maxHeight: .infinity)
                Theme.line.frame(height: 1)
                BottomBar().background(Theme.background).zIndex(1)
            }
            line
            InspectorView().frame(width: 292).background(Theme.background).zIndex(1)
            line
            ToolRail().frame(width: 62).background(Theme.background).zIndex(1)
        }
        .background(Theme.background)
        .foregroundStyle(Theme.ink)
        .font(Theme.font(12.5))
        .ignoresSafeArea(edges: .top)
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .savePreset: GroupSheet(savesPreset: true)
                case .copyChoice: GroupSheet(savesPreset: false)
                case .export: ExportSheet()
                }
            }
            .background(Theme.background).foregroundStyle(Theme.ink).font(Theme.font(12.5))
        }
        .alert("That didn’t work", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private var line: some View { Theme.line.frame(width: 1) }
}

/// Photo name and the main actions.
struct TopBar: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 4) {
            IconButton("sidebar.left", "Show or hide photos and presets (⌃⌘S)") { model.showsSidebar.toggle() }.padding(.trailing, 6)
            if let source = model.source {
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.url.lastPathComponent).font(Theme.font(13, .medium)).lineLimit(1).truncationMode(.middle)
                    Text(model.hasUnsavedChange ? "Saving…" : "Saved").font(Theme.font(10.5)).foregroundStyle(Theme.muted)
                        .help("Edits save by themselves as you work")
                }
            }
            Spacer(minLength: 12)
            Group {
                IconButton("arrow.uturn.backward", "Undo (⌘Z)") { model.undo() }.disabled(!model.canUndo)
                IconButton("arrow.uturn.forward", "Redo (⇧⌘Z)") { model.redo() }.disabled(!model.canRedo)
                Button("Before") { model.showOriginal.toggle() }.buttonStyle(QuietButton(selected: model.showOriginal))
                    .help("Show the photo before edits (\\)").uiCheck("before")
                Button("Copy") { model.copyEdits() }.buttonStyle(QuietButton())
                    .help("Copy these edits, except crop, masks and blurs (⌘C)").uiCheck("copy")
                Button("Paste") { model.pasteEdits() }.buttonStyle(QuietButton()).disabled(!model.canPaste)
                    .help("Paste edits onto this photo (⌘V)").uiCheck("paste")
                Button("Export") { model.sheet = .export }.buttonStyle(MainButton()).disabled(model.isExporting)
                    .help("Save the finished photo (⌘E)").padding(.leading, 6).uiCheck("export")
            }
            .disabled(model.source == nil)
        }
        .padding(.leading, model.showsSidebar ? 12 : 84).padding(.trailing, 14).frame(height: 52)
    }
}

/// Grid and rulers on the left, zoom on the right.
struct BottomBar: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport
    @AppStorage("grid") private var grid = GridKind.off
    @AppStorage("rulers") private var rulers = false
    @State private var choosing = false

    var body: some View {
        HStack(spacing: 4) {
            Button { choosing.toggle() } label: {
                HStack(spacing: 6) { Image(systemName: "grid").font(.system(size: 12)); Text(grid == .off ? "Grid" : grid.rawValue) }
            }
            .buttonStyle(QuietButton(selected: grid != .off)).help("Choose a grid to lay over the photo (G turns it on and off)").uiCheck("grid")
            .popover(isPresented: $choosing, arrowEdge: .top) { GuideOptions() }
            Button { rulers.toggle() } label: {
                HStack(spacing: 6) { Image(systemName: "ruler").font(.system(size: 12)); Text("Rulers") }
            }
            .buttonStyle(QuietButton(selected: rulers)).help("Show or hide rulers (R)").uiCheck("rulers button")
            Spacer(minLength: 12)
            Group {
                Button("Fit") { viewport.glide(to: nil) }.buttonStyle(QuietButton(selected: viewport.zoom == .fit)).help("Show the whole photo (⌘0)")
                IconButton("minus", "Zoom out (⌘−)") { viewport.step(-1) }.disabled(viewport.zoom == .fit)
                TrackSlider(value: Binding(get: { Double(viewport.position) }, set: { viewport.position = CGFloat($0) }),
                            range: 0...1, neutral: 0, track: nil, reset: { viewport.glide(to: nil) })
                    .frame(width: 170, height: 18).help("Drag to zoom. Double-click to fit the photo.")
                    .accessibilityRepresentation { Slider(value: Binding(get: { Double(viewport.position) }, set: { viewport.position = CGFloat($0) })) { Text("Zoom") } }
                    .uiCheck("zoom")
                IconButton("plus", "Zoom in (⌘+)") { viewport.step(1) }.disabled(viewport.scale >= Viewport.maximum)
                Menu {
                    Button("Fit") { viewport.glide(to: nil) }
                    ForEach([25, 50, 100, 200, 400, 800], id: \.self) { p in Button("\(p)%") { viewport.glide(to: CGFloat(p) / 100) } }
                } label: { Text(zoomText).monospacedDigit().frame(width: 42, alignment: .trailing) }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(QuietButton()).fixedSize().help("Choose a zoom level")
            }
            .disabled(model.tool == .crop)
        }
        .padding(.horizontal, 10).frame(height: 40)
        .disabled(model.source == nil).opacity(model.source == nil ? 0.45 : 1)
    }

    private var zoomText: String { model.source == nil ? "–" : "\(Int((viewport.scale * 100).rounded()))%" }
}

/// The tools, always in the same place.
struct ToolRail: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        VStack(spacing: 4) {
            tool("Edit", "slider.horizontal.3", "Light, color and effects (E)", [.none, .whiteBalance])
            tool("Crop", "crop.rotate", "Crop, turn and bend (C)", [.crop], changed: geometryChanged)
            tool("Masks", "circle.dashed.inset.filled", "Change one part of the photo (M)", [.mask], changed: !model.settings.masks.isEmpty)
            tool("Blur", "aqi.medium", "Radial, motion and other blurs (B)", [.blur], changed: !model.settings.blurs.isEmpty)
            Spacer()
        }
        .padding(.top, 14)
        .disabled(model.source == nil).opacity(model.source == nil ? 0.45 : 1)
    }

    private var geometryChanged: Bool {
        model.settings != model.settings.applying(EditSettings(), groups: [.geometry], for: nil)
    }

    private func tool(_ name: String, _ icon: String, _ help: String, _ tools: [Tool], changed: Bool = false) -> some View {
        RailButton(name: name, icon: icon, selected: tools.contains(model.tool), changed: changed) { model.tool = tools[0] }
            .help(help).uiCheck("tool " + name)
    }
}

private struct RailButton: View {
    let name: String, icon: String, selected: Bool, changed: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17)).frame(height: 21)
                Text(name).font(Theme.font(10, selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Theme.accent : Theme.muted)
            .frame(width: 50, height: 50)
            .background(selected || hover ? Theme.wash : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) { if changed { Circle().fill(Theme.accent).frame(width: 5, height: 5).padding(6) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
