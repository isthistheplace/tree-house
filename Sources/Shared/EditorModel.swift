import ImageIO
import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

enum Tool { case none, crop, mask, blur, whiteBalance }

/// A line pulled out of the rulers, 0...1 across or down the photo.
struct Guide: Identifiable, Equatable { var id = UUID(); var vertical: Bool; var at: CGFloat }

struct BrushTip: Equatable {
    var radius = 0.04 // fraction of the photo's longer side
    var softness = 60.0
    var erase = false
}

/// State of the one photo being edited, shared by every part of the window.
@MainActor
final class EditorModel: ObservableObject {
    static let shared = EditorModel()

    // Photo and edits
    @Published private(set) var source: PhotoSource?
    @Published var settings = EditSettings() { didSet { if settings != oldValue { refreshLayout(); settingsChanged() } } }
    @Published private(set) var isLoading = false
    @Published private(set) var rendered: RenderedView?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    // Photos in progress
    @Published private(set) var entries: [LibraryEntry] = []
    @Published private(set) var currentID: UUID?
    @Published private(set) var thumbnails: [UUID: PlatformImage] = [:]

    // View
    let viewport = Viewport()
    @Published var showOriginal = false { didSet { requestRender() } }
    @Published var tool = Tool.none { didSet { if tool != oldValue { toolChanged(from: oldValue) } } }
    @Published var showsSidebar = true

    // Crop
    @Published private(set) var aspect = AspectPreset.original
    /// Width over height typed in by hand; used instead of `aspect` when set.
    @Published private(set) var customAspect: Double?
    @Published private(set) var aspectTurned = false

    // Masks and blurs
    @Published var selectedMask: UUID? { didSet { if selectedMask != oldValue { painting = false; pickingColor = false; requestRender() } } }
    @Published var selectedBlur: UUID?
    /// Shows the selected mask in red.
    @Published var showMask = false { didSet { requestRender() } }
    @Published var brush = BrushTip()
    @Published var painting = false
    @Published var pickingColor = false { didSet { if pickingColor != oldValue { requestRender() } } }
    /// Short work the user is waiting for.
    @Published private(set) var busy: String?
    private var strokeInProgress = false

    // Lines pulled from the rulers; they belong to the window, not the photo's edits
    @Published var guides: [Guide] = []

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
    private let library = LibraryStore()
    /// Undo steps of the other photos, kept until the app quits.
    private var history: [UUID: (undo: [EditSettings], redo: [EditSettings])] = [:]
    private var thumbnailDue = false
    /// The app's checks swap in a private one, so they never touch your clipboard.
    var clipboard = Clipboard.general { didSet { refreshPaste() } }

    private var rendering = false, renderAgain = false
    private var loadID = UUID()
    private var restoring = false
    private var committed = EditSettings()
    private var undoStack: [EditSettings] = [], redoStack: [EditSettings] = []
    private var commitTask: Task<Void, Never>?, noticeTask: Task<Void, Never>?

    /// From the original photo to what is on screen, and back.
    private(set) var map = GeometryMap(full: CGSize(width: 1, height: 1), settings: EditSettings())
    private var zoomTask: Task<Void, Never>?, lastZoomRender = Date.distantPast

    init() {
        viewport.changed = { [weak self] live in self?.viewChanged(live) }
        reloadPresets()
        refreshPaste()
        entries = library.load()
        #if os(iOS)
        entries = entries.map { $0.moved(to: photosFolder) }
        #endif
        for e in entries { thumbnails[e.id] = PlatformImage(contentsOfFile: library.thumbnail(e.id).path) }
    }

    // MARK: Opening

    static let photoTypes: [UTType] = [.rawImage, .jpeg, .heic, .heif, .png, .tiff, .webP, .bmp]

    #if os(macOS)
    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.photoTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose one or more photos to edit"
        if panel.runModal() == .OK { add(panel.urls) }
    }
    #endif

    /// Adds photos to the list and opens the first one.
    func add(_ urls: [URL]) {
        guard let first = urls.first else { return }
        for url in urls.dropFirst().reversed() where entry(for: url) == nil {
            entries.insert(LibraryEntry(url: url), at: 0)
        }
        open(first)
    }

    /// Opens the photo from last time, so work continues where it stopped.
    func reopenLast() {
        guard source == nil, !isLoading, let last = entries.max(by: { $0.lastOpened < $1.lastOpened }), let url = last.locate() else { return }
        open(url, id: last.id)
    }

    func open(_ entry: LibraryEntry) {
        guard entry.id != currentID || source == nil else { return }
        guard let url = entry.locate() else {
            errorMessage = "“\(entry.name)” can’t be found. It may have been deleted, or its drive may not be connected. Your edits are still saved."
            return
        }
        open(url, id: entry.id)
    }

    private func entry(for url: URL) -> LibraryEntry? {
        let path = url.standardizedFileURL.path
        return entries.first { $0.path == path }
    }

    func open(_ url: URL, id entryID: UUID? = nil) {
        commit()
        let id = UUID()
        loadID = id
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try PhotoSource(url: url) }
            await self.finishOpening(result, entryID: entryID, id: id)
        }
    }

    private func finishOpening(_ result: Result<PhotoSource, Error>, entryID: UUID?, id: UUID) {
        guard id == loadID else { return } // a newer photo was opened meanwhile
        isLoading = false
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let photo):
            commit() // edits made to the previous photo while this one loaded
            if let old = currentID { history[old] = (undoStack, redoStack) }

            var item = entries.first { $0.id == entryID } ?? entry(for: photo.url) ?? LibraryEntry(url: photo.url)
            var saved = item.settings ?? EditSettings()
            do { saved = try editStore.load(for: photo.url) ?? saved } catch {
                if item.settings == nil {
                    errorMessage = "The saved edits for this photo could not be read, so it opens unedited. Making a change will replace them."
                }
            }
            item.path = photo.url.standardizedFileURL.path
            item.bookmark = try? photo.url.bookmarkData()
            item.lastOpened = Date()
            item.settings = saved
            if let i = entries.firstIndex(where: { $0.id == item.id }) { entries[i] = item } else { entries.insert(item, at: 0) }
            currentID = item.id
            saveLibrary()

            tool = .none
            source = photo
            rendered = nil
            restoring = true; settings = saved; restoring = false
            refreshLayout()
            committed = saved
            let past = history[item.id]
            undoStack = past?.undo ?? []; redoStack = past?.redo ?? []; updateUndoState()
            viewport.reset(); showOriginal = false; selectedMask = nil; selectedBlur = nil; guides = []
            thumbnailDue = true
            requestRender()
        }
    }

    /// Saves the photo and puts it away. It stays in the list.
    func close() {
        commit()
        loadID = UUID(); isLoading = false
        if let old = currentID { history[old] = (undoStack, redoStack) }
        tool = .none
        source = nil; currentID = nil; rendered = nil
        restoring = true; settings = EditSettings(); restoring = false
        committed = settings; undoStack = []; redoStack = []; updateUndoState()
    }

    /// Takes a photo off the list. The photo and the edits saved beside it stay.
    func remove(_ entry: LibraryEntry) {
        if entry.id == currentID { close() }
        entries.removeAll { $0.id == entry.id }
        history[entry.id] = nil; thumbnails[entry.id] = nil
        try? FileManager.default.removeItem(at: library.thumbnail(entry.id))
        saveLibrary()
    }

    private func saveLibrary() {
        do { try library.save(entries) }
        catch { errorMessage = "Your list of photos could not be saved: \(error.localizedDescription)" }
    }

    /// Keeps the small picture in the list up to date with the edits.
    private func updateThumbnail() {
        guard thumbnailDue, !rendering, viewport.zoom == .fit, tool != .crop, shownMask == nil, !showOriginal, settings == committed,
              let id = currentID, let image = rendered?.image else { return }
        thumbnailDue = false
        let k = min((Platform.isTouch ? 420 : 160) / CGFloat(max(image.width, image.height)), 1)
        let w = max(Int(CGFloat(image.width) * k), 1), h = max(Int(CGFloat(image.height) * k), 1)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return }
        #if os(macOS)
        thumbnails[id] = NSImage(cgImage: small, size: NSSize(width: w, height: h))
        #else
        thumbnails[id] = UIImage(cgImage: small)
        #endif
        let url = library.thumbnail(id)
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(file, small, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            CGImageDestinationFinalize(file)
        }
    }

    // MARK: Edits, undo and autosave

    private func settingsChanged() {
        requestRender()
        guard !restoring else { return }
        // A slider drag becomes one undo step: commit once things settle.
        commitTask?.cancel()
        guard !strokeInProgress else { return }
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
        if let i = entries.firstIndex(where: { $0.id == currentID }) { entries[i].settings = settings; saveLibrary() }
        thumbnailDue = true
        updateThumbnail()
    }

    var hasUnsavedChange: Bool { source != nil && settings != committed }

    /// Edits save by themselves; this is for peace of mind.
    func saveNow() {
        commit()
        if source != nil { show("Saved. You can close Tree House and pick this up later.") }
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
        if !s.masks.contains(where: { $0.id == selectedMask }) { selectedMask = s.masks.last?.id }
        if !s.blurs.contains(where: { $0.id == selectedBlur }) { selectedBlur = s.blurs.last?.id }
        updateUndoState()
        save()
    }

    private func updateUndoState() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }

    func resetAll() { settings = EditSettings(); selectedMask = nil; selectedBlur = nil; if tool == .crop { matchAspect() }; commit() }
    func rotate(clockwise: Bool) {
        guard source != nil else { return }
        settings.rotate(clockwise: clockwise)
        if let a = customAspect { customAspect = 1 / a }
    }

    // MARK: Tools

    private func toolChanged(from old: Tool) {
        painting = false; pickingColor = false
        if tool != .none { showOriginal = false }
        viewport.locked = tool == .crop
        if tool == .crop { matchAspect() }
        if tool == .mask, selectedMask == nil { selectedMask = settings.masks.last?.id }
        if tool == .blur, selectedBlur == nil { selectedBlur = settings.blurs.last?.id }
        if tool == .mask, let m = currentMask, m.kind == .brush { painting = true }
        refreshLayout()
        requestRender()
    }

    /// Leaves whatever is in use, one step at a time. False if there was nothing to leave.
    func escape() -> Bool {
        if pickingColor { pickingColor = false }
        else if painting, currentMask?.kind != .brush { painting = false }
        else if tool != .none { tool = .none }
        else if showOriginal { showOriginal = false }
        else { return false }
        return true
    }

    func toggle(_ t: Tool) { if source != nil { tool = tool == t ? .none : t } }

    // MARK: Crop proportions

    /// Size of the turned, uncropped photo.
    private var frameSize: CGSize {
        guard let source else { return CGSize(width: 1, height: 1) }
        return Pipeline.outputSize(source.fullSize, settings: settings, includeCrop: false)
    }
    /// Locked crop shape as width / height in pixels; nil is free.
    var cropAspect: Double? {
        if let customAspect { return customAspect }
        let f = frameSize, own = Double(f.width / f.height)
        switch aspect {
        case .free: return nil
        case .original: return aspectTurned ? 1 / own : own
        default:
            let r = aspect.ratio ?? 1
            return (own >= 1) != aspectTurned ? r : 1 / r
        }
    }
    func choose(_ a: AspectPreset) { customAspect = nil; aspect = a; if a == .original { aspectTurned = false }; fitCrop() }
    func chooseCustom(_ ratio: Double) { customAspect = min(max(ratio, 0.1), 10); fitCrop() }
    func turnAspect() {
        if let a = customAspect { customAspect = 1 / a } else { aspectTurned.toggle() }
        fitCrop()
    }
    private func fitCrop() {
        guard let a = cropAspect else { return }
        settings.crop = CropMath.fit(settings.crop, ratio: a * Double(frameSize.height / frameSize.width))
    }
    /// Starts from the photo's own proportions, or from those of the crop already made.
    private func matchAspect() {
        customAspect = nil; aspectTurned = false; aspect = .original
        let f = frameSize, c = settings.crop, now = c.width * Double(f.width) / (c.height * Double(f.height))
        guard !c.isFull else { return }
        for a in AspectPreset.allCases where a != .free {
            for turned in [false, true] {
                aspect = a; aspectTurned = turned
                if let r = cropAspect, abs(r / now - 1) < 0.004 { return }
            }
        }
        aspect = .free; aspectTurned = false
    }

    /// Switches between a straight crop and one with four loose corners.
    var cropsCorners: Bool {
        get { settings.corners != nil }
        set {
            guard newValue != cropsCorners else { return }
            if newValue { settings.corners = CornerCrop(settings.crop) } else {
                let b = settings.corners?.bounds ?? CropRect()
                settings.corners = nil; settings.crop = b
                matchAspect()
            }
        }
    }

    // MARK: Masks and blurs

    var currentMask: Mask? { settings.masks.first { $0.id == selectedMask } }
    var currentBlur: Blur? { settings.blurs.first { $0.id == selectedBlur } }

    func change(mask id: UUID? = nil, _ work: (inout Mask) -> Void) {
        if let i = settings.masks.firstIndex(where: { $0.id == id ?? selectedMask }) { work(&settings.masks[i]) }
    }
    func changeBlur(_ id: UUID? = nil, _ work: (inout Blur) -> Void) {
        if let i = settings.blurs.firstIndex(where: { $0.id == id ?? selectedBlur }) { work(&settings.blurs[i]) }
    }

    /// Red shows until the first adjustment, so it is clear what the mask covers.
    private var shownMask: UUID? {
        guard tool == .mask, !showOriginal, let m = currentMask, !pickingColor else { return nil }
        return showMask || strokeInProgress || m.adjust == LocalAdjustments() ? m.id : nil
    }

    /// The middle of what is on screen, in the original photo.
    private var spotInView: CGPoint {
        let p = toPhoto(CGPoint(x: viewport.size.width / 2, y: viewport.size.height / 2))
        return CGPoint(x: min(max(p.x, 0.1), 0.9), y: min(max(p.y, 0.1), 0.9))
    }

    func add(_ kind: Mask.Kind) {
        var m = Mask(kind)
        let c = spotInView
        switch kind {
        case .radial: m.area = Area(x: c.x, y: c.y, radiusX: 0.2, radiusY: 0.2)
        case .linear: m.area = Area(x: c.x, y: c.y, radiusX: 0.25, radiusY: 0.12, angle: uprightAngle)
        case .brightness: m.area.feather = 30
        default: break
        }
        let insert = { [weak self] in
            guard let self else { return }
            self.commit()
            self.tool = .mask
            self.settings.masks.append(m)
            self.selectedMask = m.id
            self.painting = kind == .brush
            self.pickingColor = kind == .color
            self.brush.erase = false
        }
        if kind == .subject { findSubject(then: insert) } else { insert() }
    }

    func add(_ kind: Blur.Kind) {
        var b = Blur(kind)
        let c = spotInView
        b.area.x = c.x; b.area.y = c.y
        if kind == .tiltShift || kind == .motion { b.area.angle = uprightAngle }
        let insert = { [weak self] in
            guard let self else { return }
            self.commit()
            self.tool = .blur
            self.settings.blurs.append(b)
            self.selectedBlur = b.id
        }
        if kind == .background { findSubject(then: insert) } else { insert() }
    }

    /// Placed shapes live on the original photo; this makes new ones start level on screen.
    private var uprightAngle: Double { Double((4 - settings.quarterTurns % 4) % 4) * 90 }

    private func findSubject(then work: @escaping @MainActor () -> Void) {
        guard let source, busy == nil else { return }
        busy = "Finding the subject…"
        renderQueue.async {
            let found = source.subjectMask() != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy = nil
                    guard source === self.source else { return }
                    if found { work() } else { self.show("No clear subject found. Try the brush instead.") }
                }
            }
        }
    }

    func deleteMask(_ id: UUID) {
        commit()
        settings.masks.removeAll { $0.id == id }
        if selectedMask == id { selectedMask = settings.masks.last?.id }
        commit()
    }
    func deleteBlur(_ id: UUID) {
        commit()
        settings.blurs.removeAll { $0.id == id }
        if selectedBlur == id { selectedBlur = settings.blurs.last?.id }
        commit()
    }
    var hasSelection: Bool { (tool == .mask && currentMask != nil) || (tool == .blur && currentBlur != nil) }
    func deleteSelection() {
        if tool == .mask, let id = selectedMask { deleteMask(id) } else if tool == .blur, let id = selectedBlur { deleteBlur(id) }
    }
    func duplicateSelection() {
        commit()
        if tool == .mask, var m = currentMask {
            m.id = UUID(); m.area.x = min(m.area.x + 0.04, 1); m.area.y = min(m.area.y + 0.04, 1)
            settings.masks.append(m); selectedMask = m.id
        } else if tool == .blur, var b = currentBlur {
            b.id = UUID(); settings.blurs.append(b); selectedBlur = b.id
        }
        commit()
    }

    /// Adds to the stroke being painted; `first` starts a new one. `p` is in canvas points.
    func paint(at p: CGPoint, first: Bool) {
        guard let source, let mask = currentMask else { return }
        let q = toPhoto(p), x = (Double(q.x) * 1e4).rounded() / 1e4, y = (Double(q.y) * 1e4).rounded() / 1e4
        strokeInProgress = true
        if first {
            change { $0.strokes.append(BrushStroke(points: [x, y], radius: brush.radius, softness: brush.softness, erase: brush.erase != mask.inverted)) }
        } else if let last = mask.strokes.last?.points.suffix(2), last.count == 2 {
            let f = source.fullSize, long = Double(max(f.width, f.height))
            let moved = hypot((x - last.first!) * Double(f.width), (y - last.last!) * Double(f.height)) / long
            if moved > max(brush.radius * 0.12, 0.0006) { change { $0.strokes[$0.strokes.count - 1].points += [x, y] } }
        }
    }
    func endDrag() {
        guard strokeInProgress else { return }
        strokeInProgress = false
        commit()
        requestRender()
    }
    /// Holds back undo steps until a drag on the photo ends.
    func beginDrag() { strokeInProgress = tool == .mask && painting }

    func pickColor(at p: CGPoint) {
        guard let source, let id = selectedMask else { return }
        let spot = toPhoto(p), current = settings
        guard CGRect(x: 0, y: 0, width: 1, height: 1).contains(spot) else { return }
        renderQueue.async { [renderer] in
            let color = renderer.color(at: spot, source: source, settings: current)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard source === self.source, let color else { return }
                    self.change(mask: id) { $0.color = color }
                    self.pickingColor = false
                }
            }
        }
    }

    // MARK: Copy, paste and presets

    func copyEdits(groups: Set<SettingsGroup> = SettingsGroup.defaults) {
        guard source != nil, let data = try? SettingsBundle(settings: settings, groups: groups).encoded() else { return }
        clipboard.editsData = data
        refreshPaste()
        show(Platform.isTouch ? "Edits copied. Open another photo to paste them." : "Edits copied. Open another photo and press ⌘V.")
    }

    func pasteEdits() {
        guard source != nil, let data = clipboard.editsData,
              let bundle = try? SettingsBundle.decode(data) else { return }
        apply(bundle)
        show("Edits pasted")
    }

    func refreshPaste() { canPaste = clipboard.holdsEdits }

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

    #if os(macOS)
    /// Asks where to save, then exports.
    func exportWithPanel(_ options: ExportOptions) {
        guard let source else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [options.format.type]
        panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-edited." + options.format.fileExtension
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { export(options, to: url) }
    }
    #endif

    /// `then` takes over once the file is written; without it a short message says where it went.
    func export(_ options: ExportOptions, to url: URL, then: (@MainActor () -> Void)? = nil) {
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
                case .success: if let then { then() } else { self.show("Saved \(url.lastPathComponent)", file: url) }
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
    /// For the export window.
    func framedPreview(_ frame: FrameOptions) async -> CGImage? {
        guard let source else { return nil }
        let settings = settings, space = displaySpace
        return await withCheckedContinuation { done in
            renderQueue.async { [renderer] in
                done.resume(returning: renderer.framedPreview(source, settings: settings, frame: frame, longEdge: 900, display: space))
            }
        }
    }

    private var displaySpace: CGColorSpace? {
        #if os(macOS)
        (NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible })?.screen?.colorSpace?.cgColorSpace
        #else
        nil // iPhone screens are Display P3, which is what the renderer uses by itself
        #endif
    }

    /// Lets go of decoded photos when the system runs low on memory.
    func freeMemory() { renderQueue.async { [renderer] in renderer.freeMemory() } }

    var includeCrop: Bool { tool != .crop }

    private func refreshLayout() {
        guard let source else { return }
        map = GeometryMap(full: source.fullSize, settings: settings, includeCrop: includeCrop)
        if viewport.photoSize != map.output { viewport.photoSize = map.output }
    }

    /// Canvas points to the original photo, 0...1 from its top left.
    func toPhoto(_ p: CGPoint) -> CGPoint {
        let r = viewport.photoRect
        return map.photo(from: CGPoint(x: (p.x - r.minX) / max(r.width, 1), y: (p.y - r.minY) / max(r.height, 1)))
    }
    func toCanvas(_ p: CGPoint) -> CGPoint {
        let r = viewport.photoRect, o = map.output(from: p)
        return CGPoint(x: r.minX + o.x * r.width, y: r.minY + o.y * r.height)
    }

    /// While zooming, the picture on screen is resized at once and redrawn sharply a moment later.
    private func viewChanged(_ live: Bool) {
        zoomTask?.cancel()
        guard live, -lastZoomRender.timeIntervalSinceNow < 0.25 else { lastZoomRender = Date(); requestRender(); return }
        zoomTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 70_000_000)
            if !Task.isCancelled { self?.lastZoomRender = Date(); self?.requestRender() }
        }
    }

    // MARK: Rendering

    /// Renders the newest state; requests made during a render collapse into one more.
    func requestRender() {
        guard !rendering else { renderAgain = true; return }
        guard let source, viewport.size.width > 1, viewport.size.height > 1 else { return }
        let r = viewport.photoRect, visible = r.intersection(CGRect(origin: .zero, size: viewport.size))
        guard !visible.isEmpty else { return }
        rendering = true
        let settings = shownSettings, crop = includeCrop, zoom = viewport.scale, space = displaySpace, mask = shownMask
        let region = CGRect(x: (visible.minX - r.minX) / r.width, y: (visible.minY - r.minY) / r.height,
                            width: visible.width / r.width, height: visible.height / r.height)
        renderQueue.async { [renderer] in
            let result = autoreleasepool {
                renderer.view(source, settings: settings, zoom: zoom, region: region, includeCrop: crop, showing: mask, display: space)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.rendering = false
                    if source === self.source, let result { self.rendered = result }
                    if self.renderAgain { self.renderAgain = false; self.requestRender() } else { self.updateThumbnail() }
                }
            }
        }
    }

    var isRendering: Bool { rendering }

    /// `p` is in canvas points.
    func pickWhiteBalance(at p: CGPoint) {
        let point = toPhoto(p)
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
