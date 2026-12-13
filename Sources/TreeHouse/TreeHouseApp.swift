import AppKit
import SwiftUI

@main
struct TreeHouseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = EditorModel.shared

    var body: some Scene {
        Window("Tree House", id: "main") {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.light)
                .tint(Theme.accent)
                .frame(minWidth: 1060, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Photos…") { model.openPanel() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Progress") { model.saveNow() }.keyboardShortcut("s").disabled(model.source == nil)
                Button("Export…") { model.sheet = .export }.keyboardShortcut("e").disabled(model.source == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(model.source == nil)
                Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
            CommandGroup(before: .toolbar) {
                Button("Zoom In") { model.zoomIn() }.keyboardShortcut("+")
                Button("Zoom Out") { model.zoomOut() }.keyboardShortcut("-")
                Button("Fit in Window") { model.zoom = .fit }.keyboardShortcut("0")
                Button("Actual Size") { if model.tool != .crop { model.zoom = .full } }.keyboardShortcut("1")
                Divider()
            }
            CommandMenu("Photo") {
                Button("Copy Edits") { model.copyEdits() }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy Some Edits…") { model.sheet = .copyChoice }.keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(model.source == nil)
                Button("Paste Edits") { model.pasteEdits() }.keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(!model.canPaste)
                Button("Save as Preset…") { model.sheet = .savePreset }.keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(model.source == nil)
                Divider()
                Button("Crop") { model.tool = model.tool == .crop ? .none : .crop }.keyboardShortcut("k").disabled(model.source == nil)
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
        // Zoom in works with and without Shift: "+" shares a key with "=".
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                  e.charactersIgnoringModifiers == "=", EditorModel.shared.sheet == nil else { return e }
            EditorModel.shared.zoomIn()
            return nil
        }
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
