import AppKit
import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

enum Tool { case none, crop, whiteBalance }
enum ZoomLevel: CGFloat, CaseIterable { case fit = 0, full = 1, double = 2 }

/// State of the one photo being edited, shared by every part of the window.
@MainActor
final class EditorModel: ObservableObject {
    static let shared = EditorModel()

    // Photo and edits
    @Published private(set) var source: PhotoSource?
    @Published var settings = EditSettings() { didSet { if settings != oldValue { settingsChanged() } } }
    @Published private(set) var isLoading = false
    @Published private(set) var rendered: RenderedView?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    // View
    @Published var showOriginal = false { didSet { requestRender() } }
    @Published var tool = Tool.none { didSet { if tool == .crop { zoom = .fit }; requestRender() } }
    @Published var zoom = ZoomLevel.fit { didSet { requestRender() } }
    @Published var center = CGPoint(x: 0.5, y: 0.5) { didSet { if center != oldValue { requestRender() } } }
    /// Locked crop shape as width / height in pixels; nil is free.
    @Published var cropAspect: Double?

    // Presets, copy/paste, messages
    @Published private(set) var presets: [Preset] = []
    @Published private(set) var canPaste = false
    @Published var sheet: Sheet?
    @Published var errorMessage: String?
    @Published private(set) var notice: Notice?
    @Published private(set) var isExporting = false

    enum Sheet: String, Identifiable { case savePreset, copyChoice, export; var id: String { rawValue } }
    struct Notice: Equatable { var text: String; var file: URL? }

    private let renderer = Renderer()
    private let renderQueue = DispatchQueue(label: "render", qos: .userInteractive)
    private let editStore = EditStore()
    private let presetStore = PresetStore()
    /// The app's checks swap in a private one, so they never touch your clipboard.
    var clipboard = NSPasteboard.general { didSet { refreshPaste() } }
    private static let pasteType = NSPasteboard.PasteboardType("local.safelight.edits")

    private var viewSize = CGSize.zero, pixelScale: CGFloat = 2
    private var rendering = false, renderAgain = false
    private var loadID = UUID()
    private var restoring = false
    private var committed = EditSettings()
    private var undoStack: [EditSettings] = [], redoStack: [EditSettings] = []
    private var commitTask: Task<Void, Never>?, noticeTask: Task<Void, Never>?

    init() {
        reloadPresets()
        refreshPaste()
    }

    // MARK: Opening

    static let photoTypes: [UTType] = [.rawImage, .jpeg, .heic, .heif, .png, .tiff, .webP, .bmp]

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.photoTypes
        panel.message = "Choose a photo to edit"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        commit()
        let id = UUID()
        loadID = id
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try PhotoSource(url: url) }
            await self.finishOpening(result, id: id)
        }
    }

    private func finishOpening(_ result: Result<PhotoSource, Error>, id: UUID) {
        guard id == loadID else { return } // a newer photo was opened meanwhile
        isLoading = false
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let photo):
            commit() // edits made to the previous photo while this one loaded
            var saved = EditSettings()
            do { saved = try editStore.load(for: photo.url) ?? saved } catch {
                errorMessage = "The saved edits for this photo could not be read, so it opens unedited. Making a change will replace them."
            }
            source = photo
            rendered = nil
            restoring = true; settings = saved; restoring = false
            committed = saved
            undoStack = []; redoStack = []; updateUndoState()
            tool = .none; zoom = .fit; center = CGPoint(x: 0.5, y: 0.5); showOriginal = false; cropAspect = nil
            requestRender()
        }
    }

    // MARK: Edits, undo and autosave

    private func settingsChanged() {
        requestRender()
        guard !restoring else { return }
        // A slider drag becomes one undo step: commit once things settle.
        commitTask?.cancel()
        commitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { self?.commit() }
        }
    }

    /// Records an undo step and saves the edits next to the photo.
    func commit() {
        commitTask?.cancel(); commitTask = nil
        guard source != nil, settings != committed else { return }
        undoStack.append(committed)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack = []
        committed = settings
        updateUndoState()
        save()
    }

    private func save() {
        guard let source else { return }
        do { try editStore.save(settings, for: source.url) }
        catch { errorMessage = "Your edits could not be saved: \(error.localizedDescription)" }
    }

    func undo() {
        commit()
        guard let s = undoStack.popLast() else { return }
        redoStack.append(committed)
        restore(s)
    }

    func redo() {
        commit()
        guard let s = redoStack.popLast() else { return }
        undoStack.append(committed)
        restore(s)
    }

    private func restore(_ s: EditSettings) {
        committed = s
        restoring = true; settings = s; restoring = false
        updateUndoState()
        save()
    }

    private func updateUndoState() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }

    func resetAll() { settings = EditSettings(); commit() }
    func rotate(clockwise: Bool) {
        settings.rotate(clockwise: clockwise)
        if let a = cropAspect { cropAspect = 1 / a }
    }

    // MARK: Copy, paste and presets

    func copyEdits(groups: Set<SettingsGroup> = SettingsGroup.defaults) {
        guard source != nil, let data = try? SettingsBundle(settings: settings, groups: groups).encoded() else { return }
        clipboard.clearContents()
        clipboard.setData(data, forType: Self.pasteType)
        refreshPaste()
        show("Edits copied. Open another photo and paste them.")
    }

    func pasteEdits() {
        guard source != nil, let data = clipboard.data(forType: Self.pasteType),
              let bundle = try? SettingsBundle.decode(data) else { return }
        apply(bundle)
        show("Edits pasted")
    }

    func refreshPaste() { canPaste = clipboard.availableType(from: [Self.pasteType]) != nil }

    private func apply(_ bundle: SettingsBundle) {
        commit()
        settings = settings.applying(bundle.settings, groups: bundle.groups, for: source?.asShot)
        commit()
    }

    func apply(_ preset: Preset) {
        guard source != nil else { return }
        apply(preset.bundle)
        show("Applied “\(preset.name)”")
    }

    private func reloadPresets() { presets = presetStore.all() }

    private func changePresets(_ work: () throws -> Void) {
        do { try work() } catch { errorMessage = "The preset could not be changed: \(error.localizedDescription)" }
        reloadPresets()
    }

    func savePreset(name: String, groups: Set<SettingsGroup>) {
        changePresets { try presetStore.save(Preset(name: name, bundle: SettingsBundle(settings: settings, groups: groups))) }
        show("Saved “\(name)”")
    }
    func rename(_ preset: Preset, to name: String) {
        var p = preset; p.name = name
        changePresets { try presetStore.save(p) }
    }
    func updateFromCurrent(_ preset: Preset) {
        var p = preset; p.bundle = SettingsBundle(settings: settings, groups: preset.bundle.groups)
        changePresets { try presetStore.save(p) }
        show("Updated “\(p.name)”")
    }
    func delete(_ preset: Preset) { changePresets { try presetStore.delete(preset) } }

    // MARK: Export

    /// Asks where to save, then exports.
    func exportWithPanel(_ options: ExportOptions) {
        guard let source else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [options.format.type]
        panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-edited." + options.format.fileExtension
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { export(options, to: url) }
    }

    func export(_ options: ExportOptions, to url: URL) {
        guard let source, !isExporting else { return }
        commit()
        isExporting = true
        let settings = settings, context = renderer.context
        // Shares the preview queue: one decode at a time keeps memory use down.
        renderQueue.async {
            let result = Result { try Exporter.export(source, settings: settings, options: options, to: url, context: context) }
            Task { @MainActor in
                self.isExporting = false
                switch result {
                case .success: self.show("Saved \(url.lastPathComponent)", file: url)
                case .failure(let e): self.errorMessage = e.localizedDescription
                }
            }
        }
    }

    func show(_ text: String, file: URL? = nil) {
        notice = Notice(text: text, file: file)
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: file == nil ? 2_500_000_000 : 8_000_000_000)
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    // MARK: Layout of the photo in the window

    /// What the preview should show right now.
    private var shownSettings: EditSettings {
        showOriginal ? EditSettings().applying(settings, groups: [.geometry], for: nil) : settings
    }
    var includeCrop: Bool { tool != .crop }

    /// Finished size in photo pixels.
    var outputSize: CGSize {
        guard let source else { return .zero }
        return Pipeline.outputSize(source.fullSize, settings: settings, includeCrop: includeCrop)
    }

    /// Screen pixels per photo pixel.
    var effectiveZoom: CGFloat {
        let o = outputSize
        guard zoom == .fit, o.width > 0, o.height > 0 else { return max(zoom.rawValue, 0.01) }
        let pad: CGFloat = tool == .crop ? 64 : 24
        return max(min((viewSize.width - pad) * pixelScale / o.width, (viewSize.height - pad) * pixelScale / o.height, 2), 0.01)
    }

    /// Where the whole photo sits in the canvas, in points. Larger than the canvas when zoomed in.
    var photoRect: CGRect {
        let z = effectiveZoom / pixelScale
        let size = CGSize(width: outputSize.width * z, height: outputSize.height * z)
        func origin(_ view: CGFloat, _ photo: CGFloat, _ c: CGFloat) -> CGFloat {
            photo <= view ? (view - photo) / 2 : min(max(view / 2 - photo * c, view - photo), 0)
        }
        return CGRect(x: origin(viewSize.width, size.width, center.x),
                      y: origin(viewSize.height, size.height, center.y), width: size.width, height: size.height)
    }

    func photoPoint(_ p: CGPoint) -> CGPoint {
        let r = photoRect
        return CGPoint(x: (p.x - r.minX) / max(r.width, 1), y: (p.y - r.minY) / max(r.height, 1))
    }

    func pan(from start: CGPoint, by d: CGSize) {
        let r = photoRect
        func move(_ c: CGFloat, _ delta: CGFloat, _ photo: CGFloat, _ view: CGFloat) -> CGFloat {
            guard photo > view else { return 0.5 }
            let half = view / photo / 2
            return min(max(c - delta / photo, half), 1 - half)
        }
        center = CGPoint(x: move(start.x, d.width, r.width, viewSize.width),
                         y: move(start.y, d.height, r.height, viewSize.height))
    }

    func toggleZoom(at p: CGPoint? = nil) {
        guard tool != .crop else { return }
        if zoom == .fit {
            let target = p.map(photoPoint) ?? CGPoint(x: 0.5, y: 0.5)
            zoom = .full
            center = target
            pan(from: target, by: .zero) // keeps the centre within the photo
        } else { zoom = .fit }
    }

    func setView(size: CGSize, pixelScale s: CGFloat) {
        guard size != viewSize || s != pixelScale else { return }
        objectWillChange.send()
        viewSize = size; pixelScale = s
        requestRender()
    }

    // MARK: Rendering

    /// Renders the newest state; requests made during a render collapse into one more.
    private func requestRender() {
        guard !rendering else { renderAgain = true; return }
        guard let source, viewSize.width > 1, viewSize.height > 1 else { return }
        rendering = true
        let settings = shownSettings, crop = includeCrop, zoom = effectiveZoom, r = photoRect
        let visible = r.intersection(CGRect(origin: .zero, size: viewSize))
        let region = CGRect(x: (visible.minX - r.minX) / r.width, y: (visible.minY - r.minY) / r.height,
                            width: visible.width / r.width, height: visible.height / r.height)
        renderQueue.async { [renderer] in
            let result = autoreleasepool {
                renderer.view(source, settings: settings, zoom: zoom, region: region, includeCrop: crop)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.rendering = false
                    if source === self.source, let result { self.rendered = result }
                    if self.renderAgain { self.renderAgain = false; self.requestRender() }
                }
            }
        }
    }

    var isRendering: Bool { rendering }

    func pickWhiteBalance(at point: CGPoint) {
        guard let source, CGRect(x: 0, y: 0, width: 1, height: 1).contains(point) else { return }
        let current = settings
        renderQueue.async { [renderer] in
            let wb = renderer.whiteBalance(neutralAt: point, source: source, settings: current)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard source === self.source else { return }
                    if let wb { self.settings.whiteBalance = wb; self.tool = .none }
                    else { self.show("That spot is too dark to measure. Try a light grey area.") }
                }
            }
        }
    }
}
