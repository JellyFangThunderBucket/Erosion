import Combine
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChromatikStudioView: View {
    private enum SectionSelection: String, CaseIterable, Identifiable {
        case dialer = "Dialer", wallpaper = "Wallpaper"
        var id: Self { self }
    }

    let initialCollection: String?
    @State private var selection: SectionSelection = .dialer
    @State private var dialers: [ChromatikStoredAsset] = []
    @State private var wallpapers: [ChromatikStoredAsset] = []
    @State private var editor: StudioDialerDraft?
    @State private var wallpaper: ChromatikStoredAsset?
    @State private var importSelection: SectionSelection?
    @State private var showingImporter = false
    @State private var showingExporter = false
    @State private var export: StudioExport?
    @State private var busy = false
    @State private var error: String?
    @State private var renaming: ChromatikStoredAsset?
    @State private var showingRename = false
    @State private var newName = ""
    @State private var removing: ChromatikStoredAsset?
    @State private var showingRemoval = false

    init(initialCollection: String? = nil) {
        self.initialCollection = initialCollection
    }

    var body: some View {
        List {
            Picker("Studio", selection: $selection) {
                ForEach(SectionSelection.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            if selection == .dialer {
                Section("Dialer themes") {
                    Button { editor = StudioDialerDraft() } label: { Label("New Dialer", systemImage: "square.and.pencil") }
                    Button { chooseImport(.dialer) } label: { Label("Import Dialer ZIP", systemImage: "tray.and.arrow.down") }
                    if dialers.isEmpty { Text("Saved designs will appear here.").foregroundStyle(.secondary) }
                    ForEach(dialers) { item in
                        Button { openDialer(item) } label: { collectionRow(item, systemImage: "circle.grid.3x3.fill") }
                            .contextMenu {
                                Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(item) }
                                Button("Export ZIP", systemImage: "square.and.arrow.up") { exportDialer(item) }
                                Button(role: .destructive) { beginRemoval(item) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
            } else {
                Section {
                    Button { chooseImport(.wallpaper) } label: { Label("Import .tendies Package", systemImage: "tray.and.arrow.down") }
                    if wallpapers.isEmpty { Text("Import a PosterBoard package to build your collection.").foregroundStyle(.secondary) }
                    ForEach(wallpapers) { item in
                        Button { wallpaper = item } label: { collectionRow(item, systemImage: "photo.on.rectangle") }
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { beginRename(item) }
                                Button("Export Package", systemImage: "square.and.arrow.up") { exportWallpaper(item) }
                                Button(role: .destructive) { beginRemoval(item) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    Text("Wallpaper collections")
                } footer: {
                    Text("Studio checks package structure and keeps the original archive for export. PosterBoard installation is available from Erosion Customization when supported.")
                }
            }
        }
        .chromatikWorkspace()
        .navigationTitle("Studio")
        .disabled(busy)
        .overlay { if busy { ProgressView().padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) } }
        .chromatikSingleFileImporter(isPresented: $showingImporter, allowedContentTypes: [.data]) { result in
            guard let type = importSelection else { return }
            importSelection = nil
            switch result {
            case .success(let url): importFile(url, type: type)
            case .failure(let error): self.error = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $showingExporter, document: export, contentType: export?.type ?? .zip,
                      defaultFilename: export?.name) { result in
            if case .failure(let error) = result { self.error = error.localizedDescription }
            export = nil
        }
        .sheet(item: $editor, onDismiss: refresh) { draft in
            NavigationStack { StudioDialerEditor(draft: draft) }
        }
        .sheet(item: $wallpaper) { item in
            NavigationStack { StudioWallpaperDetail(item: item) }
        }
        .task(id: initialCollection) {
            do {
                try await reload()
                guard let initialCollection, let id = UUID(uuidString: initialCollection) else { return }
                if let item = dialers.first(where: { $0.id == id }) {
                    selection = .dialer
                    openDialer(item)
                } else if let item = wallpapers.first(where: { $0.id == id }) {
                    selection = .wallpaper
                    wallpaper = item
                }
            } catch { self.error = error.localizedDescription }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chromatikStudioRestored)) { _ in refresh() }
        .alert("Studio", isPresented: hasError) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
        .alert("Rename Collection", isPresented: $showingRename) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                guard let item = renaming else { return }
                let name = StudioLibrary.collectionName(newName)
                run {
                    try await ChromatikRestorationStore.shared.rename(item.asset, to: name)
                    try await reload()
                }
            }
        }
        .confirmationDialog("Delete Collection?", isPresented: $showingRemoval, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let item = removing else { return }
                run {
                    try await ChromatikRestorationStore.shared.remove(item.asset)
                    try await reload()
                }
            }
        } message: { Text(removing?.name ?? "") }
    }

    private var hasError: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private func collectionRow(_ item: ChromatikStoredAsset, systemImage: String) -> some View {
        HStack(spacing: 12) {
            if let thumbnail = item.thumbnail, let image = UIImage(data: thumbnail) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 42, height: 42).clipped()
            } else {
                Image(systemName: systemImage).frame(width: 42, height: 42).foregroundStyle(.tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).foregroundStyle(.primary)
                Text(item.modified.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func chooseImport(_ type: SectionSelection) {
        importSelection = type
        showingImporter = true
    }

    private func beginRename(_ item: ChromatikStoredAsset) {
        newName = item.name
        renaming = item
        showingRename = true
    }

    private func beginRemoval(_ item: ChromatikStoredAsset) {
        removing = item
        showingRemoval = true
    }

    private func reload() async throws {
        dialers = try await ChromatikRestorationStore.shared.assets(in: .dialer)
        wallpapers = try await ChromatikRestorationStore.shared.assets(in: .wallpaper)
    }

    private func refresh() {
        Task {
            do { try await reload() }
            catch { self.error = error.localizedDescription }
        }
    }

    private func run(failureMessage: String? = nil, _ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch {
                self.error = [failureMessage, error.localizedDescription].compactMap { $0 }.joined(separator: "\n\n")
            }
        }
    }

    private func openDialer(_ item: ChromatikStoredAsset) {
        run { editor = try await readDialer(item) }
    }

    private func readDialer(_ item: ChromatikStoredAsset) async throws -> StudioDialerDraft {
        guard let data = try await ChromatikRestorationStore.shared.read(item.asset) else { throw StudioFormatError.missingCollection }
        return try await Task.detached(priority: .userInitiated) { try JSONDecoder().decode(StudioDialerDraft.self, from: data) }.value
    }

    private func duplicate(_ item: ChromatikStoredAsset) {
        run {
            var draft = try await readDialer(item)
            draft.id = UUID()
            draft.name = String(draft.name.prefix(75)) + " Copy"
            try await StudioDialerEditor.save(draft)
            try await reload()
            editor = draft
        }
    }

    private func importFile(_ url: URL, type: SectionSelection) {
        run(failureMessage: type == .dialer ? "Couldn’t import the Dialer ZIP." : "Couldn’t import the PosterBoard package.") {
            switch type {
            case .dialer:
                let draft = try await Task.detached(priority: .userInitiated) { try StudioLibrary.dialer(from: url) }.value
                try await StudioDialerEditor.save(draft)
                try await reload()
                editor = draft
            case .wallpaper:
                let package = try await Task.detached(priority: .userInitiated) { try StudioLibrary.wallpaper(from: url) }.value
                try await ChromatikRestorationStore.shared.save(package.data, to: .init(kind: .wallpaper, id: UUID()), name: package.name,
                                                                  metadata: package.metadata, preview: package.preview)
                try await reload()
            }
        }
    }

    private func exportDialer(_ item: ChromatikStoredAsset) {
        run {
            let draft = try await readDialer(item)
            let data = try await Task.detached(priority: .userInitiated) { try StudioLibrary.dialerArchive(draft) }.value
            export = StudioExport(data: data, name: StudioLibrary.exportName(draft.name), type: .zip)
            showingExporter = true
        }
    }

    private func exportWallpaper(_ item: ChromatikStoredAsset) {
        run {
            guard let data = try await ChromatikRestorationStore.shared.read(item.asset) else { throw StudioFormatError.missingCollection }
            export = StudioExport(data: data, name: StudioLibrary.exportName(item.name), type: StudioExport.wallpaperType)
            showingExporter = true
        }
    }
}

nonisolated struct StudioExport: FileDocument {
    static let wallpaperType = UTType(importedAs: "party.jbdot.tendies", conformingTo: .data)
    static var readableContentTypes: [UTType] { [.zip, wallpaperType] }
    let data: Data
    let name: String
    let type: UTType

    init(data: Data, name: String, type: UTType) {
        self.data = data
        self.name = name.isEmpty ? "Collection" : name
        self.type = type
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.init(data: data, name: configuration.file.preferredFilename ?? "Collection", type: configuration.contentType)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct StudioWallpaperDetail: View {
    let item: ChromatikStoredAsset
    @Environment(\.dismiss) private var dismiss
    @State private var gallery: [UIImage] = []
    @State private var loaded = false
    @State private var fullscreen = false
    @State private var error: String?

    var body: some View {
        List {
            Section("Package") {
                if let metadata = item.metadata, let manifest = try? JSONDecoder().decode(StudioWallpaperManifest.self, from: metadata) {
                    LabeledContent("Provider", value: manifest.provider.rawValue)
                    LabeledContent("Descriptors", value: String(manifest.descriptors))
                }
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file))
            }
            Section("Previews") {
                if !loaded { ProgressView("Reading package previews…") }
                else if let error { Label(error, systemImage: "exclamationmark.triangle") }
                else if gallery.isEmpty { Text("No decodable still images in this package.").foregroundStyle(.secondary) }
                else {
                    Button { fullscreen = true } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(uiImage: gallery[0]).resizable().scaledToFit().frame(maxHeight: 280)
                            Label("Full-Screen Preview", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                }
            }
        }
        .chromatikWorkspace()
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        .task {
            defer { loaded = true }
            do {
                guard let data = try await ChromatikRestorationStore.shared.read(item.asset) else { throw StudioFormatError.missingCollection }
                let worker = Task.detached(priority: .userInitiated) { try StudioLibrary.wallpaperGallery(data) }
                let previews = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                gallery = previews.compactMap { UIImage(data: $0) }
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: $fullscreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                TabView {
                    ForEach(gallery.indices, id: \.self) { index in
                        Image(uiImage: gallery[index]).resizable().scaledToFit()
                            .accessibilityLabel("Wallpaper preview \(index + 1)")
                    }
                }
                .tabViewStyle(.page)
                Button { fullscreen = false } label: {
                    Image(systemName: "xmark").font(.headline).padding(12).background(.regularMaterial, in: Circle())
                }
                .accessibilityLabel("Close Preview")
                .padding()
            }
            .preferredColorScheme(.dark)
        }
    }
}
