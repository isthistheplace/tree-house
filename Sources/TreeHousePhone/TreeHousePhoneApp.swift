import PhotoCore
import SwiftUI

@main
struct TreeHousePhoneApp: App {
    @StateObject private var model = EditorModel.shared
    @StateObject private var importer = PhotoImporter()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.viewport)
                .environmentObject(importer)
                .tint(Theme.accent)
                .onOpenURL { importer.add([$0], to: model) }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in model.freeMemory() }
        }
        .onChange(of: phase) {
            // The system may close the app at any time once it leaves the screen.
            if phase == .active { model.refreshPaste() } else { model.commit() }
        }
    }
}

/// The list of photos, or the one being edited.
struct RootView: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var importer: PhotoImporter

    var body: some View {
        Group {
            if model.source != nil || model.isLoading { EditorScreen() } else { LibraryScreen() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if importer.isBusy { HStack(spacing: 10) { ProgressView(); Text("Adding photos…") }.modifier(Pill()) }
        }
        .background(Theme.background)
        .foregroundStyle(Theme.ink)
        .font(Theme.font(12.5))
        .alert("That didn’t work", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }
}
