import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct StudioDialerEditor: View {
    private enum ImportMode { case key, background, batch }

    @Environment(\.dismiss) private var dismiss
    @State private var draft: StudioDialerDraft
    @State private var original: StudioDialerDraft
    @State private var selected: StudioDialerKey = .one
    @State private var images: [StudioDialerKey: UIImage]
    @State private var backgroundImage: UIImage?
    @State private var importMode: ImportMode = .key
    @State private var showingImporter = false
    @State private var export: StudioExport?
    @State private var showingExporter = false
    @State private var showingDiscard = false
    @State private var busy = false
    @State private var error: String?
    @State private var status: String?

    init(draft: StudioDialerDraft) {
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
        _images = State(initialValue: draft.keys.compactMapValues { UIImage(data: $0.image) })
        _backgroundImage = State(initialValue: draft.background.flatMap { UIImage(data: $0.image) })
    }

    var body: some View {
        Form {
            Section("Keypad Preview") {
                keypadPreview
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                TextField("Collection name", text: $draft.name)
                if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Button("Assign Image", systemImage: "photo.badge.plus") { request(.key) }
                Button("Batch Assign Images", systemImage: "photo.on.rectangle.angled") { request(.batch) }
                if draft.keys[selected] != nil {
                    let key = selected
                    cropControls(keyAsset(key))
                    Toggle("Show Letters and Number", isOn: keyAsset(key).showLabel)
                    Button(role: .destructive) {
                        draft.keys[key] = nil
                        images[key] = nil
                    } label: {
                        Label("Remove Key Image", systemImage: "xmark.circle")
                    }
                }
            } header: {
                Text("Key \(selected.accessibilityName)")
            } footer: {
                Text("Batch import assigns images alphabetically, starting with 1 and ending with #.")
            }
            Section("Style") {
                ColorPicker("Key fill", selection: color(\.keyColor), supportsOpacity: false)
                ColorPicker("Lettering", selection: color(\.letteringColor), supportsOpacity: false)
                Picker("Typeface", selection: $draft.typeface) {
                    ForEach(StudioDialerDraft.Typeface.allCases) { Text($0.rawValue).tag($0) }
                }
                slider("Type scale", value: $draft.typeScale, in: 0.65...1.5)
                Stepper("Export size · \(draft.keySize) px", value: $draft.keySize, in: 50...640, step: 5)
                Toggle("Circular keys", isOn: $draft.circleKeys)
                Button("Randomize Style", systemImage: "shuffle") { draft.randomize() }
            }
            Section {
                ColorPicker("Preview canvas", selection: color(\.backgroundColor), supportsOpacity: false)
                Button("Assign Background Image", systemImage: "photo") { request(.background) }
                if draft.background != nil {
                    cropControls(backgroundAsset)
                    Button(role: .destructive) {
                        draft.background = nil
                        backgroundImage = nil
                    } label: {
                        Label("Remove Background Image", systemImage: "xmark.circle")
                    }
                }
            } header: {
                Text("Background")
            } footer: {
                Text("TelephonyUI ZIPs contain keypad images. Background artwork fills keys without an assigned image. The canvas color is saved with the editable design.")
            }
        }
        .chromatikWorkspace()
        .navigationTitle("Dialer Designer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    if draft != original { showingDiscard = true } else { dismiss() }
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { exportArchive() } label: { Label("Export ZIP", systemImage: "square.and.arrow.up") }
                    .accessibilityLabel("Export ZIP")
                Button("Save", action: saveDraft)
            }
        }
        .interactiveDismissDisabled(busy || draft != original)
        .disabled(busy)
        .overlay { if busy { ProgressView().padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) } }
        .chromatikFileImporter(isPresented: $showingImporter, allowedContentTypes: [.image], allowsMultipleSelection: importMode == .batch) { result in
            switch result {
            case .success(let urls): importArtwork(urls, mode: importMode)
            case .failure(let error):
                guard (error as? CocoaError)?.code != .userCancelled else { return }
                self.error = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $showingExporter, document: export, contentType: .zip, defaultFilename: export?.name) { result in
            if case .failure(let error) = result { self.error = error.localizedDescription }
            export = nil
        }
        .confirmationDialog("Discard Unsaved Changes?", isPresented: $showingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
        }
        .alert("Dialer Designer", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private var keypadPreview: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(StudioDialerKey.allCases) { key in
                Button { selected = key } label: { keyPreview(key) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Key \(key.accessibilityName)")
                    .accessibilityAddTraits(key == selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: 290)
        .padding(16)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Color(cgColor: draft.backgroundColor.cgColor)
                if let background = draft.background, let backgroundImage {
                    fittedArt(backgroundImage, asset: background).opacity(0.45)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func keyPreview(_ key: StudioDialerKey) -> some View {
        let shape = draft.circleKeys ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 9))
        let assignment = draft.keys[key]
        let showLabel = assignment?.showLabel != false
        return GeometryReader { proxy in
            let unit = proxy.size.width
            ZStack {
                if showLabel { Color(cgColor: draft.keyColor.cgColor) }
                if let image = images[key] ?? backgroundImage, let asset = assignment ?? draft.background {
                    fittedArt(image, asset: asset)
                    if showLabel {
                        let lettering = draft.letteringColor
                        let lightInk = lettering.red + lettering.green + lettering.blue > 1.5
                        (lightInk ? Color.black : Color.white).opacity(0.45)
                    }
                }
                if showLabel {
                    Text(key.displaySymbol)
                        .font(.custom(draft.typeface.postScriptName, size: unit * 0.39 * draft.typeScale))
                        .position(x: unit * 0.5, y: unit * (key.lettering.isEmpty ? 0.5 : 0.43))
                    if !key.lettering.isEmpty {
                        Text(key.lettering)
                            .font(.custom(draft.typeface.postScriptName, size: unit * 0.12 * draft.typeScale))
                            .position(x: unit * 0.5, y: unit * 0.71)
                    }
                }
            }
            .foregroundStyle(Color(cgColor: draft.letteringColor.cgColor))
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(shape)
        .overlay { shape.stroke(selected == key ? Color.accentColor : Color.white.opacity(0.18), lineWidth: selected == key ? 3 : 1) }
        .contentShape(shape)
    }

    private func fittedArt(_ image: UIImage, asset: StudioDialerDraft.Asset) -> some View {
        GeometryReader { proxy in
            let place = StudioDialerRenderer.placed(size: image.size, in: proxy.size, asset: asset)
            Image(uiImage: image).resizable()
                .frame(width: place.width, height: place.height)
                .position(x: place.midX, y: place.midY)
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func cropControls(_ asset: Binding<StudioDialerDraft.Asset>) -> some View {
        Group {
            slider("Image zoom", value: asset.zoom, in: 1...3)
            slider("Crop horizontal", value: asset.horizontal, in: -1...1)
            slider("Crop vertical", value: asset.vertical, in: -1...1)
        }
    }

    private func slider(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(label, value: value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: value, in: range).accessibilityLabel(label)
        }
    }

    private func color(_ path: WritableKeyPath<StudioDialerDraft, StudioRGB>) -> Binding<Color> {
        Binding(get: { Color(cgColor: draft[keyPath: path].cgColor) }, set: { color in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            if UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                draft[keyPath: path] = StudioRGB(red: red, green: green, blue: blue)
            }
        })
    }

    private func keyAsset(_ key: StudioDialerKey) -> Binding<StudioDialerDraft.Asset> {
        Binding(get: { draft.keys[key] ?? .init(image: Data()) }, set: { draft.keys[key] = $0 })
    }

    private var backgroundAsset: Binding<StudioDialerDraft.Asset> {
        Binding(get: { draft.background ?? .init(image: Data()) }, set: { draft.background = $0 })
    }

    private func request(_ mode: ImportMode) {
        importMode = mode
        showingImporter = true
    }

    private func importArtwork(_ urls: [URL], mode: ImportMode) {
        guard !urls.isEmpty else { return }
        guard urls.count <= StudioDialerKey.allCases.count else {
            error = "Select at most 12 images."
            return
        }
        let chosenKey = selected
        let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        run {
            let imported = try await Task.detached(priority: .userInitiated) { try StudioLibrary.artwork(from: sorted) }.value
            guard let first = imported.first else { return }
            switch mode {
            case .key:
                draft.keys[chosenKey] = .init(image: first)
                images[chosenKey] = UIImage(data: first)
            case .background:
                draft.background = .init(image: first)
                backgroundImage = UIImage(data: first)
            case .batch:
                for (key, data) in zip(StudioDialerKey.allCases, imported) {
                    draft.keys[key] = .init(image: data)
                    images[key] = UIImage(data: data)
                }
            }
            status = "Imported \(imported.count) \(imported.count == 1 ? "image" : "images")."
        }
    }

    private func saveDraft() {
        let snapshot = draft
        run {
            let saved = try await Self.save(snapshot)
            draft = saved
            original = saved
            status = "Saved to Dialer themes."
        }
    }

    private func exportArchive() {
        let snapshot = draft
        run {
            let data = try await Task.detached(priority: .userInitiated) { try StudioLibrary.dialerArchive(snapshot) }.value
            export = StudioExport(data: data, name: StudioLibrary.exportName(snapshot.name), type: .zip)
            showingExporter = true
        }
    }

    @discardableResult
    static func save(_ draft: StudioDialerDraft) async throws -> StudioDialerDraft {
        var normalized = draft
        normalized.name = StudioLibrary.collectionName(draft.name)
        let snapshot = normalized
        let result = try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = try encoder.encode(snapshot)
            let preview = try StudioDialerRenderer.png(for: .two, draft: snapshot, size: 126)
            return (data, preview)
        }.value
        try await ChromatikRestorationStore.shared.save(result.0, to: .init(kind: .dialer, id: normalized.id), name: normalized.name, preview: result.1)
        return normalized
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { self.error = error.localizedDescription }
        }
    }
}
