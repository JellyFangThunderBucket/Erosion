import SwiftUI
import UIKit

private struct ChromatikStorage: Sendable {
    let capacity: Int64
    let available: Int64

    nonisolated static func read() throws -> Self {
        let values = try URL.documentsDirectory.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey
        ])
        guard let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacity,
              total > 0, free >= 0 else {
            throw CocoaError(.fileReadUnknown)
        }
        return Self(capacity: Int64(total), available: Int64(free))
    }
}

struct ChromatikDashboard: View {
    @Environment(\.chromatikAppearance) private var appearance
    @EnvironmentObject private var manager: ErosionManager
    @AppStorage("tendiesArray") private var upstreamWallpapers: [TendiesObject] = []
    @State private var storage: ChromatikStorage?
    @State private var storageLoading = true

    let collections: [ChromatikCollectionLink]
    let revisions: [ChromatikRevision]
    let recentFiles: [ChromatikExplorerBookmark]
    let inventoryError: String?
    let onTab: (ChromatikTab) -> Void
    let onOpen: (ChromatikExplorerBookmark) -> Void
    let onCollection: (ChromatikCollectionLink) -> Void
    let onRestore: () -> Void
    let onLegacy: () -> Void

    private var deviceModel: String {
        let identifier = machineName()
        #if targetEnvironment(simulator)
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? identifier
        return "\(model) (Simulator)"
        #else
        return identifier == "iPhone18,2" ? "iPhone 17 Pro Max · \(identifier)" : identifier
        #endif
    }

    private var compatibility: String {
        #if targetEnvironment(simulator)
        "Simulator · device customization unavailable"
        #else
        isSupported() ? "OS passes Erosion’s version check" : "OS outside Erosion’s supported range"
        #endif
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text("iOS Customization Studio")
                        .font(.title3.weight(.semibold))
                    Label(compatibility, systemImage: "iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
                metric("Model", deviceModel)
                metric(device.systemName, "\(device.systemVersion) (\(buildNumber()))")
                metric("App version", "v\(AppInfo.appVersion) (\(AppInfo.appBuild))")
                storageRow
            } header: { heading("Device", "cpu") }
            .listRowBackground(appearance.palette.panel)

            Section {
                Button { onTab(.explorer) } label: { Label("Browse files", systemImage: "folder") }
                Button { onTab(.studio) } label: { Label("Open Studio", systemImage: "slider.horizontal.3") }
                Button { onRestore() } label: { Label("Backup & Restore", systemImage: "clock.arrow.circlepath") }
                Button { onLegacy() } label: { Label("Erosion Customization", systemImage: "gearshape.2") }
            } header: { heading("Shortcuts", "arrow.up.right.square") }
            .listRowBackground(appearance.palette.panel)

            Section {
                metric("Dialer container", manager.mpContainerHash.isEmpty ? "Missing configuration" : "Configured")
                metric("PosterBoard container", manager.pbContainerHash.isEmpty ? "Missing configuration" : "Configured")
                metric("Device dialer assets", "Verify in Erosion")
                metric("Wallpaper packages selected in Erosion", "\(upstreamWallpapers.filter(\.isOn).count)")
            } header: { heading("Customization", "switch.2") }
            .listRowBackground(appearance.palette.panel)

            Section {
                if let inventoryError {
                    Label(inventoryError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(appearance.palette.signal)
                } else if collections.isEmpty && upstreamWallpapers.isEmpty {
                    empty("No local themes or wallpaper packages")
                }
                ForEach(collections) { collection in
                    Button { onCollection(collection) } label: {
                        dashboardLink(collection.name, subtitle: collection.kind, icon: collection.icon)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(upstreamWallpapers) { wallpaper in
                    dashboardLink(wallpaper.name, subtitle: "Erosion PosterBoard", icon: "photo.stack", showsChevron: false)
                }
            } header: { heading("Local themes and collections", "square.stack") }
            .listRowBackground(appearance.palette.panel)

            Section {
                if revisions.isEmpty { empty("No Studio changes recorded") }
                ForEach(revisions.prefix(5)) { revision in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(revision.name).lineLimit(2)
                            Text(revision.action.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(revision.date, format: .relative(presentation: .named))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            } header: { heading("Recent activity", "clock") }
            .listRowBackground(appearance.palette.panel)

            Section {
                if recentFiles.isEmpty { empty("Files opened in Explorer or Inspector appear here") }
                ForEach(recentFiles) { file in
                    Button { onOpen(file) } label: {
                        dashboardLink(file.name, subtitle: nil, icon: file.isDirectory ? "folder" : "doc")
                    }
                    .buttonStyle(.plain)
                }
            } header: { heading("Recent files", "doc.on.doc") }
            .listRowBackground(appearance.palette.panel)
        }
        .navigationTitle("Dashboard")
        .navigationBarTitleDisplayMode(.inline)
        .listStyle(.insetGrouped)
        .chromatikWorkspace()
        .task {
            storage = try? await Task.detached(priority: .utility) { try ChromatikStorage.read() }.value
            storageLoading = false
        }
    }

    @ViewBuilder
    private var storageRow: some View {
        if let storage {
            VStack(alignment: .leading, spacing: 9) {
                metric("Storage", "\(bytes(storage.available)) free of \(bytes(storage.capacity))")
                ProgressView(value: min(1, max(0, 1 - Double(storage.available) / Double(storage.capacity))))
                    .tint(appearance.palette.highlight)
                    .accessibilityLabel("Storage used")
            }
            .padding(.vertical, 3)
        } else {
            metric("Storage", storageLoading ? "Reading volume…" : "Volume information unavailable")
        }
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func heading(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(.caption, design: .monospaced, weight: .semibold))
    }

    private func empty(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func dashboardLink(_ title: String, subtitle: String?, icon: String, showsChevron: Bool = true) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .foregroundStyle(appearance.palette.accent)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}
