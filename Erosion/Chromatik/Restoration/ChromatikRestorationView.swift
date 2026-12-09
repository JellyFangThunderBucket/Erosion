import SwiftUI
import UIKit
import Combine

extension Notification.Name {
    static let chromatikStudioRestored = Self("CHROMATIK.Studio.Restored")
}

struct ChromatikRestorationView: View {
    private let store = ChromatikRestorationStore.shared
    @State private var revisions: [ChromatikRevision] = []
    @State private var originalCount = 0
    @State private var loaded = false
    @State private var isRestoring = false
    @State private var confirmRestoreAll = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Collections changed since first save", value: originalCount.formatted())
                Button(role: .destructive) {
                    confirmRestoreAll = true
                } label: {
                    Label("Restore All Originals", systemImage: "arrow.counterclockwise")
                }
                .disabled(originalCount == 0 || isRestoring)
            } footer: {
                Text("Restore All uses the first saved dialer theme or wallpaper collection for each Studio item.")
            }

            Section("Modification history") {
                if !loaded {
                    ProgressView("Reading history")
                } else if revisions.isEmpty {
                    Text("Changes to saved Studio collections appear here.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(revisions) { revision in
                        NavigationLink {
                            ChromatikRevisionView(revision: revision)
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: revision.asset.kind == .dialer ? "circle.grid.3x3" : "photo")
                                    .foregroundStyle(.tint)
                                    .frame(width: 23)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(revision.name).font(.subheadline.weight(.medium))
                                    Text("\(revision.action.title) · \(revision.asset.kind.label)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(revision.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Studio History")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .chromatikStudioRestored)) { _ in
            Task { await load() }
        }
        .confirmationDialog("Restore every Studio collection to its first saved version?", isPresented: $confirmRestoreAll, titleVisibility: .visible) {
            Button("Restore All Originals", role: .destructive) {
                Task { await restoreAll() }
            }
        } message: {
            Text("\(originalCount) Studio collections will be restored, including previously deleted collections. Current versions will be preserved in history.")
        }
        .alert("Studio History", isPresented: errorPresented) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func load() async {
        defer { loaded = true }
        do {
            revisions = try await store.history()
            originalCount = try await store.restorableOriginalCount()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func restoreAll() async {
        isRestoring = true
        defer { isRestoring = false }
        do {
            let count = try await store.restoreAllOriginals()
            if count > 0 { NotificationCenter.default.post(name: .chromatikStudioRestored, object: nil) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ChromatikRevisionView: View {
    private let store = ChromatikRestorationStore.shared
    let revision: ChromatikRevision
    @State private var comparison: ChromatikRevisionComparison?
    @State private var loaded = false
    @State private var isRestoring = false
    @State private var restored = false
    @State private var confirmRestore = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section(revision.name) {
                LabeledContent("Action", value: revision.action.title)
                LabeledContent("Date") {
                    Text(revision.date, format: .dateTime.year().month().day().hour().minute().second())
                }
            }
            if let comparison {
                Section("Comparison") {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            versionView("Before", version: comparison.before)
                            versionView("After", version: comparison.after)
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            versionView("Before", version: comparison.before)
                            versionView("After", version: comparison.after)
                        }
                    }
                }
                if revision.canRestore || restored {
                    Section {
                        Button(role: .destructive) {
                            confirmRestore = true
                        } label: {
                            Label(restoreLabel, systemImage: "arrow.counterclockwise")
                        }
                        .disabled(isRestoring || restored)
                    }
                }
            } else if !loaded {
                ProgressView("Loading comparison")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Compare Versions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Restore the version shown under Before?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(restoreLabel, role: .destructive) {
                Task { await restore() }
            }
        } message: {
            Text(comparison?.before == nil
                 ? "This removes the collection from Studio. Its versions remain available in history."
                 : "The current Studio version will be preserved in history.")
        }
        .alert("Studio History", isPresented: errorPresented) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private var restoreLabel: String {
        if restored { return "Restored" }
        return comparison?.before == nil ? "Remove Collection" : "Restore Before Version"
    }

    private func versionView(_ label: String, version: ChromatikRevisionComparison.Version?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let version {
                if let data = version.thumbnail, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 170)
                        .accessibilityHidden(true)
                }
                Text(version.name).font(.subheadline.weight(.medium))
                Text(Int64(version.byteCount), format: .byteCount(style: .file))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("No saved version").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
    }

    private func load() async {
        defer { loaded = true }
        do {
            comparison = try await store.comparison(for: revision.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        do {
            let changed = try await store.restoreBefore(revision.id)
            restored = true
            if changed { NotificationCenter.default.post(name: .chromatikStudioRestored, object: nil) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
