import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChromatikExplorerView: View {
    let store: ChromatikExplorerStore
    let onOpen: (URL, URL?) -> Void

    @Environment(\.chromatikAppearance) private var appearance
    @AppStorage("chromatik.explorer.sort") private var sort: ExplorerSort = .name
    @AppStorage("chromatik.explorer.ascending") private var ascending = true
    @AppStorage("chromatik.explorer.showHidden") private var showHidden = false

    @State private var query = ""
    @State private var filter: ExplorerFilter = .all
    @State private var directories: [URL: ExplorerDirectoryState] = [:]
    @State private var expanded: Set<URL> = []
    @State private var pages: [URL: Int] = [:]
    @State private var rows: [ExplorerOutlineItem] = []
    @State private var displayedFolder: ChromatikExplorerDestination?
    @State private var activeFolder: ChromatikExplorerDestination?
    @State private var revision = UUID()
    @State private var folderGeneration = UUID()
    @State private var selecting = false
    @State private var selection: [URL: ExplorerEntry] = [:]
    @State private var choosingFolder = false
    @State private var showingPlaces = false
    @State private var info: ExplorerEntry?
    @State private var issue: ExplorerIssue?

    private var presentation: ExplorerPresentation {
        .init(
            revision: revision, query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            sort: sort, ascending: ascending, filter: filter, showHidden: showHidden
        )
    }

    var body: some View {
        List {
            if displayedFolder == store.current {
                ForEach(rows) { item in
                    outlineRow(item)
                        .listRowInsets(.init(top: 3, leading: 12, bottom: 3, trailing: 12))
                        .listRowBackground(appearance.palette.panel)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if rows.isEmpty || displayedFolder != store.current {
                ProgressView("Reading folder…")
                    .allowsHitTesting(false)
            }
        }
        .chromatikWorkspace()
        .safeAreaInset(edge: .top, spacing: 0) { browserControls }
        .navigationTitle("Explorer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { viewOptions }
        }
        .task(id: store.current) {
            let current = store.current
            if activeFolder != current {
                activeFolder = current
                query = ""
                finishSelection()
                await reload(current)
            } else if directories[current.url] == nil {
                await load(current)
            }
        }
        .task(id: presentation) {
            let request = presentation
            let current = store.current
            if !request.query.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled else { return }
            do {
                let rendered = try await ExplorerDirectoryReader.outline(
                    root: current.url, directories: directories, expanded: expanded,
                    pages: pages, presentation: request
                )
                guard !Task.isCancelled, request == presentation, current == store.current else { return }
                displayedFolder = current
                rows = rendered
            } catch is CancellationError {
                return
            } catch {
                issue = ExplorerIssue(error)
            }
        }
        .refreshable { await reload(store.current) }
        .chromatikSingleFileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder], asCopy: false) { result in
            Task {
                do { try await store.addFolder(result.get()) }
                catch { issue = ExplorerIssue(error) }
            }
        }
        .sheet(item: $info) { ExplorerMetadataView(item: $0) }
        .sheet(isPresented: $showingPlaces) {
            ExplorerPlacesView(store: store, open: open)
        }
        .alert(
            issue?.isDenied == true ? "Access denied" : "Explorer error",
            isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })
        ) {
            Button("OK", role: .cancel) { issue = nil }
        } message: {
            Text(issue?.message ?? "")
        }
    }

    private var browserControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    showingPlaces = true
                } label: {
                    Image(systemName: "sidebar.left")
                        .frame(width: 34, height: 36)
                }
                .accessibilityLabel("Locations, favorites, and recent files")

                if !store.current.components.isEmpty {
                    Button {
                        store.navigate(to: store.current.ancestor(at: store.current.components.count - 1))
                    } label: {
                        Image(systemName: "arrow.up")
                            .frame(width: 28, height: 36)
                    }
                    .accessibilityLabel("Parent folder")
                }

                Divider().frame(height: 18)

                breadcrumb
            }
            .buttonStyle(.borderless)

            Divider()
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search this folder", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel("Clear search")
                }

                Divider().frame(height: 16)

                Menu {
                    Picker("File type", selection: $filter) {
                        ForEach(ExplorerFilter.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                } label: {
                    Label(filter.rawValue, systemImage: "line.3.horizontal.decrease")
                        .lineLimit(1)
                        .font(.caption.weight(.medium))
                }
                .accessibilityLabel("File type filter, \(filter.rawValue)")
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(minHeight: 38)

            Divider()
            HStack(spacing: 8) {
                Label("Read-only", systemImage: "lock")
                Spacer()
                if selecting {
                    Menu {
                        Button("Copy paths", systemImage: "doc.on.doc") {
                            copyPaths(selection.keys.map(\.path).sorted().joined(separator: "\n"))
                        }
                        Button("Add to favorites", systemImage: "star") {
                            store.addFavorites(selection.values.filter(\.isAccessible).map(\.destination))
                            finishSelection()
                        }
                        .disabled(!selection.values.contains(where: \.isAccessible))
                        Button("Clear selection", systemImage: "xmark") { selection.removeAll() }
                    } label: {
                        Text("\(selection.count) selected")
                            .padding(.vertical, 6)
                    }
                    .disabled(selection.isEmpty)
                    Button("Done", action: finishSelection)
                        .padding(.vertical, 6)
                        .padding(.leading, 8)
                } else {
                    Button {
                        store.toggleFavorite(store.current)
                    } label: {
                        Image(systemName: currentFavorite ? "star.fill" : "star")
                            .frame(minWidth: 36, minHeight: 30)
                    }
                    .accessibilityLabel(currentFavorite ? "Remove folder from favorites" : "Favorite current folder")
                    Button("Select") { selecting = true }
                        .frame(minHeight: 30)
                }
            }
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            Divider()
        }
        .background(appearance.palette.panel)
    }

    private var breadcrumb: some View {
        let current = store.current
        return ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    Button(current.rootName) { store.navigate(to: current.ancestor(at: 0)) }
                        .foregroundStyle(current.components.isEmpty ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .id(0)
                    ForEach(Array(current.components.enumerated()), id: \.offset) { index, component in
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Button(component) { store.navigate(to: current.ancestor(at: index + 1)) }
                            .lineLimit(1)
                            .foregroundStyle(index == current.components.count - 1 ? Color.primary : Color.secondary)
                            .id(index + 1)
                    }
                }
                .font(.callout.monospaced())
                .padding(.vertical, 7)
                .padding(.trailing, 12)
            }
            .scrollIndicators(.hidden)
            .onChange(of: current, initial: true) { _, newValue in
                scroll.scrollTo(newValue.components.count, anchor: .trailing)
            }
        }
        .accessibilityLabel("Folder path")
    }

    private var currentFavorite: Bool {
        store.favorites.contains { $0.id == store.current.bookmark.id }
    }

    private var viewOptions: some View {
        Menu {
            Button("Open Folder in Files", systemImage: "folder.badge.plus") {
                choosingFolder = true
            }
            Button("Show Locations", systemImage: "sidebar.left") { showingPlaces = true }
            Divider()
            Picker("Sort by", selection: $sort) {
                ForEach(ExplorerSort.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            Toggle("Ascending", isOn: $ascending)
            Toggle("Show Hidden Items", isOn: $showHidden)
            Divider()
            Button("Copy Folder Path", systemImage: "doc.on.doc") { copyPaths(store.current.url.path) }
            Button("Reload Folder", systemImage: "arrow.clockwise") {
                Task { await reload(store.current) }
            }
        } label: {
            Label("Explorer options", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
    }

    @ViewBuilder
    private func outlineRow(_ item: ExplorerOutlineItem) -> some View {
        switch item {
        case let .entry(entry, depth):
            entryRow(entry, depth: depth)
        case let .status(_, error, depth):
            if let error {
                VStack(alignment: .leading, spacing: 5) {
                    Label(
                        error.isDenied ? "Access denied" : "Folder unavailable",
                        systemImage: error.isDenied ? "lock" : "exclamationmark.triangle"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.palette.highlight)
                    Text(error.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .padding(.leading, indent(depth))
            } else {
                ProgressView("Reading folder…")
                    .font(.footnote)
                    .padding(.leading, indent(depth))
            }
        case let .empty(_, depth):
            Text(query.isEmpty && filter == .all ? "No visible items" : "No matching items")
                .foregroundStyle(.secondary)
                .font(.subheadline)
                .padding(.leading, indent(depth))
        case let .more(url, count, depth):
            Button {
                pages[url, default: ExplorerDirectoryReader.pageLength] += ExplorerDirectoryReader.pageLength
                revision = UUID()
            } label: {
                Label("Show more (\(count) remaining)", systemImage: "ellipsis")
                    .font(.footnote)
            }
            .padding(.leading, indent(depth))
        case let .limit(_, depth):
            Label("Directory preview is limited to 50,000 entries.", systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, indent(depth))
        }
    }

    private func entryRow(_ entry: ExplorerEntry, depth: Int) -> some View {
        HStack(spacing: 4) {
            if selecting {
                Image(systemName: selection[entry.id] == nil ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(selection[entry.id] == nil ? Color.secondary : Color.accentColor)
                    .frame(width: 32)
                    .accessibilityHidden(true)
            } else if entry.kind == .directory && entry.isAccessible {
                Button {
                    toggleExpansion(entry)
                } label: {
                    Image(systemName: expanded.contains(entry.id) ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 32, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(expanded.contains(entry.id) ? "Collapse \(entry.name)" : "Expand \(entry.name)")
            } else {
                Color.clear.frame(width: 32, height: 1)
                    .accessibilityHidden(true)
            }

            Button {
                if selecting {
                    if selection.removeValue(forKey: entry.id) == nil {
                        selection[entry.id] = entry
                    }
                } else {
                    open(entry)
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: entry.symbol)
                        .foregroundStyle(entry.isAccessible ? Color.accentColor : Color.secondary)
                        .frame(width: 19)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(entrySubtitle(entry))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection[entry.id] == nil ? [] : .isSelected)
        }
        .padding(.leading, indent(depth))
        .contextMenu {
            Button("Metadata", systemImage: "info.circle") { info = entry }
            Button("Copy Path", systemImage: "doc.on.doc") { copyPaths(entry.id.path) }
            if entry.isAccessible {
                let isFavorite = store.favorites.contains { $0.id == entry.destination.bookmark.id }
                Button(
                    isFavorite ? "Remove Favorite" : "Add Favorite",
                    systemImage: isFavorite ? "star.slash" : "star"
                ) { store.toggleFavorite(entry.destination) }
            }
        }
    }

    private func entrySubtitle(_ entry: ExplorerEntry) -> String {
        if entry.issue?.isDenied == true || entry.readable == false { return "Access denied" }
        if entry.issue != nil { return "Metadata unavailable" }
        let size = entry.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        let date = entry.modificationDate?.formatted(date: .abbreviated, time: .shortened)
        return [entry.typeName, size, date].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private func indent(_ depth: Int) -> CGFloat { CGFloat(min(depth, 9) * 13) }

    private func reload(_ destination: ChromatikExplorerDestination) async {
        guard destination == store.current else { return }
        folderGeneration = UUID()
        directories.removeAll()
        expanded.removeAll()
        pages.removeAll()
        rows.removeAll()
        await load(destination)
    }

    private func load(_ destination: ChromatikExplorerDestination) async {
        let generation = folderGeneration
        let directory = destination.url
        directories[directory] = .loading
        revision = UUID()
        do {
            let loaded = try await ExplorerDirectoryReader.load(destination)
            guard generation == folderGeneration else { return }
            directories[directory] = Task.isCancelled ? nil : loaded
        } catch is CancellationError {
            guard generation == folderGeneration else { return }
            directories.removeValue(forKey: directory)
        } catch {
            guard !Task.isCancelled, generation == folderGeneration else { return }
            directories[directory] = .failed(ExplorerIssue(error))
        }
        revision = UUID()
    }

    private func toggleExpansion(_ entry: ExplorerEntry) {
        if expanded.remove(entry.id) == nil {
            expanded.insert(entry.id)
            if directories[entry.id] == nil { Task { await load(entry.destination) } }
        }
        revision = UUID()
    }

    private func open(_ entry: ExplorerEntry) {
        guard entry.isAccessible else {
            info = entry
            return
        }
        if entry.kind == .directory {
            store.navigate(to: entry.destination)
        } else {
            store.remember(entry.destination)
            onOpen(entry.id, entry.destination.accessRoot)
        }
    }

    private func open(_ bookmark: ChromatikExplorerBookmark) {
        showingPlaces = false
        Task {
            do {
                let destination = try await store.resolve(bookmark)
                if destination.isDirectory {
                    store.navigate(to: destination)
                } else {
                    store.remember(destination)
                    onOpen(destination.url, destination.accessRoot)
                }
            } catch {
                issue = ExplorerIssue(error)
            }
        }
    }

    private func finishSelection() {
        selecting = false
        selection.removeAll()
    }
}

private struct ExplorerPlacesView: View {
    @Environment(\.dismiss) private var dismiss
    let store: ChromatikExplorerStore
    let open: (ChromatikExplorerBookmark) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Locations") {
                    ForEach(store.locations) { item in
                        shortcut(item, systemImage: "folder")
                            .swipeActions {
                                Button("Remove", role: .destructive) { store.removeLocation(item) }
                                .disabled(!item.isUserPicked)
                            }
                    }
                }
                Section("Favorites") {
                    if store.favorites.isEmpty { empty("Favorite a folder or file from its menu.") }
                    ForEach(store.favorites) { item in
                        shortcut(item, systemImage: "star")
                            .swipeActions {
                                Button("Remove", role: .destructive) { store.removeFavorite(item) }
                            }
                    }
                }
                Section("Recent Files") {
                    if store.recent.isEmpty { empty("Files you inspect appear here.") }
                    ForEach(store.recent) { item in
                        shortcut(item, systemImage: "clock")
                            .swipeActions {
                                Button("Remove", role: .destructive) { store.removeRecent(item) }
                            }
                    }
                }
            }
            .chromatikWorkspace()
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func shortcut(_ item: ChromatikExplorerBookmark, systemImage: String) -> some View {
        Button { open(item) } label: {
            Label(item.name, systemImage: systemImage)
                .foregroundStyle(.primary)
        }
    }

    private func empty(_ explanation: String) -> some View {
        Text(explanation)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

private struct ExplorerMetadataView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var attributes: ExplorerFileAttributes?
    @State private var issue: ExplorerIssue?
    let item: ExplorerEntry

    var body: some View {
        NavigationStack {
            List {
                Section("Item") {
                    LabeledContent("Name", value: item.name)
                    LabeledContent("Type", value: item.typeName)
                    if let identifier = item.type?.identifier {
                        LabeledContent("Type Identifier", value: identifier)
                    }
                    if let size = item.bytes {
                        LabeledContent("Size", value: size.formatted() + " bytes")
                    }
                    if let created = item.creationDate {
                        LabeledContent("Created", value: created.formatted())
                    }
                    if let modified = item.modificationDate {
                        LabeledContent("Modified", value: modified.formatted())
                    }
                }

                Section("Path") {
                    Text(item.id.path)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                    Button("Copy Path", systemImage: "doc.on.doc") { copyPaths(item.id.path) }
                }

                Section("Access") {
                    if let problem = item.issue ?? issue {
                        Label(problem.message, systemImage: problem.isDenied ? "lock" : "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    } else if item.readable == false {
                        Label("Access denied", systemImage: "lock")
                    } else if item.kind == .symbolicLink {
                        Label("Symbolic links are listed without following their targets.", systemImage: "link")
                            .foregroundStyle(.secondary)
                    } else if let attributes {
                        if let permissions = attributes.permissions {
                            LabeledContent("Permissions", value: permissions)
                        }
                        if let owner = attributes.owner { LabeledContent("Owner", value: owner) }
                        if let group = attributes.group { LabeledContent("Group", value: group) }
                        Label("Read-only in Explorer", systemImage: "lock")
                    } else if item.isAccessible {
                        ProgressView("Reading permissions…")
                    } else {
                        Label("Preview unavailable for this file type.", systemImage: "questionmark.circle")
                    }
                }
            }
            .chromatikWorkspace()
            .navigationTitle("Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: item.id) {
                guard item.isAccessible else { return }
                do { attributes = try await ExplorerDirectoryReader.attributes(item) }
                catch { issue = ExplorerIssue(error) }
            }
        }
    }
}

@MainActor
private func copyPaths(_ paths: String) {
    UIPasteboard.general.setItems(
        [[UTType.utf8PlainText.identifier: paths]],
        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)]
    )
}
