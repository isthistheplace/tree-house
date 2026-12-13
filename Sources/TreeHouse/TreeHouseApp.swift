import AppKit
import SwiftUI

@main
struct TreeHouseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = EditorModel.shared
    @AppStorage("grid") private var grid = GridKind.off
    @AppStorage("rulers") private var rulers = false

    var body: some Scene {
        Window("Tree House", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.viewport)
                .tint(Theme.accent)
                .frame(minWidth: 1080, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Photos…") { model.openPanel() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Progress") { model.saveNow() }.keyboardShortcut("s").disabled(model.source == nil)
                Button("Export…") { model.sheet = .export }.keyboardShortcut("e").disabled(model.source == nil)
            }
            // In a text field these act on the text; everywhere else they act on the photo.
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { if !Typing.send("undo:") { model.undo() } }.keyboardShortcut("z")
                Button("Redo") { if !Typing.send("redo:") { model.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Cut") { _ = Typing.send("cut:") }.keyboardShortcut("x")
                Button("Copy") { if !Typing.send("copy:") { model.copyEdits() } }.keyboardShortcut("c")
                Button("Paste") { if !Typing.send("paste:") { model.pasteEdits() } }.keyboardShortcut("v")
                Button("Select All") { _ = Typing.send("selectAll:") }.keyboardShortcut("a")
                Divider()
                Button("Duplicate Mask or Blur") { model.duplicateSelection() }.keyboardShortcut("d").disabled(!model.hasSelection)
                Button("Delete Mask or Blur") { model.deleteSelection() }.disabled(!model.hasSelection)
            }
            CommandGroup(before: .toolbar) {
                Button("Zoom In") { model.viewport.step(1) }.keyboardShortcut("+")
                Button("Zoom Out") { model.viewport.step(-1) }.keyboardShortcut("-")
                Button("Fit in Window") { model.viewport.glide(to: nil) }.keyboardShortcut("0")
                Button("Actual Size") { model.viewport.glide(to: 1) }.keyboardShortcut("1")
                Divider()
                Button(grid == .off ? "Show Grid" : "Hide Grid") { Overlays.toggleGrid() }.keyboardShortcut("'")
                Button(rulers ? "Hide Rulers" : "Show Rulers") { rulers.toggle() }.keyboardShortcut("r")
                Button(model.showOriginal ? "Show Edits" : "Show Before Edits") { model.showOriginal.toggle() }.disabled(model.source == nil)
                Button(model.showsSidebar ? "Hide Photos and Presets" : "Show Photos and Presets") { model.showsSidebar.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Divider()
            }
            CommandMenu("Photo") {
                Button("Copy Edits") { model.copyEdits() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(model.source == nil)
                Button("Copy Some Edits…") { model.sheet = .copyChoice }.keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(model.source == nil)
                Button("Paste Edits") { model.pasteEdits() }.keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(!model.canPaste)
                Button("Save as Preset…") { model.sheet = .savePreset }.keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(model.source == nil)
                Divider()
                Button("Crop") { model.toggle(.crop) }.keyboardShortcut("k").disabled(model.source == nil)
                Button("Masks") { model.toggle(.mask) }.disabled(model.source == nil)
                Button("Blur") { model.toggle(.blur) }.disabled(model.source == nil)
                Divider()
                Button("Rotate Left") { model.rotate(clockwise: false) }.keyboardShortcut("[").disabled(model.source == nil)
                Button("Rotate Right") { model.rotate(clockwise: true) }.keyboardShortcut("]").disabled(model.source == nil)
                Divider()
                Button("Reset All Edits") { model.resetAll() }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.source == nil)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in Keys.handle(e) ? nil : e }
        // Moving to another screen, or changing its profile, needs colors made for that screen.
        for name in [NSWindow.didChangeScreenNotification, NSWindow.didChangeScreenProfileNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { EditorModel.shared.requestRender() }
            }
        }
        if UICheck.requested { UICheck.run() } else {
            // Photos opened from Finder arrive first and take priority.
            DispatchQueue.main.async { EditorModel.shared.reopenLast() }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) { EditorModel.shared.add(urls) }
    func applicationDidBecomeActive(_ notification: Notification) { EditorModel.shared.refreshPaste() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { EditorModel.shared.commit() }
}

extension Typing {
    /// Passes a command to the text being edited. False if there is none.
    static func send(_ command: String) -> Bool {
        guard active else { return false }
        if command == "undo:" || command == "redo:" {
            let history = (NSApp.keyWindow?.firstResponder as? NSText)?.undoManager
            if command == "undo:" { if history?.canUndo == true { history?.undo() } } else if history?.canRedo == true { history?.redo() }
            return true
        }
        NSApp.sendAction(Selector(command), to: nil, from: nil)
        return true
    }
}

@MainActor enum Overlays {
    /// Turns the grid off, or back on as it last was.
    static func toggleGrid() {
        let d = UserDefaults.standard, now = d.string(forKey: "grid") ?? GridKind.off.rawValue
        if now != GridKind.off.rawValue { d.set(now, forKey: "lastGrid"); d.set(GridKind.off.rawValue, forKey: "grid") }
        else { d.set(d.string(forKey: "lastGrid") ?? GridKind.thirds.rawValue, forKey: "grid") }
    }
    static func toggleRulers() { UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "rulers"), forKey: "rulers") }
}

/// Keys that work without ⌘. They stay out of the way while typing and while a sheet is open.
@MainActor enum Keys {
    static func handle(_ e: NSEvent) -> Bool {
        let m = EditorModel.shared
        guard m.sheet == nil, m.errorMessage == nil, !Typing.active, NSApp.modalWindow == nil,
              e.window == nil || e.window?.canBecomeMain == true else { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift]), key = e.charactersIgnoringModifiers ?? ""
        // "+" shares a key with "=", so zooming in works with and without Shift.
        if flags == .command, key == "=" { m.viewport.step(1); return true }
        if flags == .command, key == "d", m.hasSelection { m.duplicateSelection(); return true }
        guard flags.isEmpty, m.source != nil else { return false }
        if e.keyCode == 53 { return m.escape() }
        if e.keyCode == 51 || e.keyCode == 117 { guard m.hasSelection else { return false }; m.deleteSelection(); return true }
        switch key {
        case "e": m.tool = .none
        case "c": m.toggle(.crop)
        case "m": m.toggle(.mask)
        case "b": m.toggle(.blur)
        case "g": Overlays.toggleGrid()
        case "r": Overlays.toggleRulers()
        case "o": if m.tool == .mask { m.showMask.toggle() }
        case "\\": m.showOriginal.toggle()
        case "[": guard m.tool == .mask else { return false }; m.brush.radius = max(m.brush.radius / 1.15, 0.001)
        case "]": guard m.tool == .mask else { return false }; m.brush.radius = min(m.brush.radius * 1.15, 0.25)
        default: return false
        }
        return true
    }
}
