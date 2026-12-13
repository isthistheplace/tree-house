import AppKit
import SwiftUI

@main
struct SafelightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = EditorModel.shared

    var body: some Scene {
        Window("Safelight", id: "main") {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1000, minHeight: 640)
        }
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Photo…") { model.openPanel() }.keyboardShortcut("o")
                Button("Export…") { model.sheet = .export }.keyboardShortcut("e").disabled(model.source == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(model.source == nil)
                Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
            CommandMenu("Photo") {
                Button("Copy Edits") { model.copyEdits() }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy Some Edits…") { model.sheet = .copyChoice }.keyboardShortcut("c", modifiers: [.command, .option])
                Button("Paste Edits") { model.pasteEdits() }.keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(!model.canPaste)
                Button("Save as Preset…") { model.sheet = .savePreset }.keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Rotate Left") { model.rotate(clockwise: false) }.keyboardShortcut("[")
                Button("Rotate Right") { model.rotate(clockwise: true) }.keyboardShortcut("]")
                Divider()
                Button("Reset All Edits") { model.resetAll() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        UICheck.runIfRequested()
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { EditorModel.shared.open(url) }
    }
    func applicationDidBecomeActive(_ notification: Notification) { EditorModel.shared.refreshPaste() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { EditorModel.shared.commit() }
}
