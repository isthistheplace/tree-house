import ImageIO
import PhotoCore
import PhotosUI
import SwiftUI

/// Photos in progress, and the way to add more.
struct LibraryScreen: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var importer: PhotoImporter
    @State private var choosingPhotos = false
    @State private var choosingFiles = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var removing: LibraryEntry?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                TreeMark().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)).frame(width: 32, height: 32)
                Text("Tree House").font(Theme.font(17, .semibold))
                Spacer()
                if !model.entries.isEmpty {
                    Menu {
                        Button("Photo Library", systemImage: "photo.on.rectangle") { choosingPhotos = true }
                        Button("Files", systemImage: "folder") { choosingFiles = true }
                    } label: { Label("Add", systemImage: "plus") }
                        .menuStyle(.button).buttonStyle(MainButton())
                }
            }
            .padding(.horizontal, 18).frame(height: 56)
            Theme.line.frame(height: 1)
            if model.entries.isEmpty { emptyState } else { grid }
        }
        .disabled(importer.isBusy)
        .photosPicker(isPresented: $choosingPhotos, selection: $picked, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            importer.add(picked, to: model)
            picked = []
        }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: EditorModel.photoTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importer.add(urls, to: model)
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Remove this photo?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { entry in
            Button("Remove photo and edits", role: .destructive) { model.remove(entry); PhotoFolder.delete(entry) }
        } message: { _ in Text("This deletes Tree House’s copy and its edits. The photo you added it from stays where it is.") }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            TreeMark().stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 110, height: 110)
            Text("What would you like to edit?").font(Theme.font(18, .medium))
            Text("Photos you edit stay here, so you can come back to them.").font(Theme.font(13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button("Choose from Photos") { choosingPhotos = true }.buttonStyle(MainButton()).padding(.top, 10)
            Button("Choose from Files") { choosingFiles = true }.buttonStyle(QuietButton(outlined: true))
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 16) {
                ForEach(model.entries) { e in
                    Button { model.open(e) } label: { PhotoCell(entry: e, edited: model.thumbnails[e.id]) }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Remove…", systemImage: "trash", role: .destructive) { removing = e } }
                }
            }
            .padding(18)
        }
    }
}

private struct PhotoCell: View {
    let entry: LibraryEntry
    /// The picture with its edits; there is none until the photo has been opened once.
    let edited: UIImage?
    @State private var plain: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Theme.wash.aspectRatio(1, contentMode: .fit)
                .overlay { if let image = edited ?? plain { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(entry.name).font(Theme.font(12)).lineLimit(1).truncationMode(.middle)
            Text((entry.settings ?? EditSettings()) == EditSettings() ? "No edits yet" : "Edited").font(Theme.font(11)).foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: entry.path) {
            guard edited == nil, plain == nil else { return }
            let path = entry.path
            plain = await Task.detached(priority: .utility) { Self.small(path) }.value
        }
    }

    nonisolated private static func small(_ path: String) -> UIImage? {
        guard let file = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 480]
        return CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
