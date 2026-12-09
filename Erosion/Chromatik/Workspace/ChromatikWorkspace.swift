import SwiftUI

enum ChromatikTab: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case explorer = "Explorer"
    case studio = "Studio"
    case inspector = "Inspector"
    case tools = "Tools"

    var id: Self { self }

    var icon: String {
        switch self {
        case .dashboard: "rectangle.grid.2x2"
        case .explorer: "folder"
        case .studio: "slider.horizontal.3"
        case .inspector: "doc.text.magnifyingglass"
        case .tools: "wrench.and.screwdriver"
        }
    }
}

struct ChromatikCollectionLink: Identifiable {
    let id: UUID
    let name: String
    let kind: String
    let icon: String
}

private enum WorkspaceSheet: String, Identifiable {
    case palette, settings, restore, legacy
    var id: Self { self }
}

struct ChromatikWorkspace: View {
    @AppStorage("chromatik.appearance") private var appearance = ChromatikAppearance.system
    @Environment(\.scenePhase) private var scenePhase
    @State private var explorer = ChromatikExplorerStore()
    @State private var tab = ChromatikTab.dashboard
    @State private var activeSheet: WorkspaceSheet?
    @State private var nextSheet: WorkspaceSheet?
    @State private var collectionID: String?
    @State private var selectedTool: ChromatikTool?
    @State private var inspectorFile: URL?
    @State private var inspectorAccessRoot: URL?
    @State private var routeID = UUID()
    @State private var studioRouteID = UUID()
    @State private var toolsRouteID = UUID()
    @State private var collections: [ChromatikCollectionLink] = []
    @State private var revisions: [ChromatikRevision] = []
    @State private var inventoryError: String?
    @State private var openError: String?

    var body: some View {
        TabView(selection: $tab) {
            Tab(ChromatikTab.dashboard.rawValue, systemImage: ChromatikTab.dashboard.icon, value: ChromatikTab.dashboard) {
                NavigationStack { dashboard }
            }
            Tab(ChromatikTab.explorer.rawValue, systemImage: ChromatikTab.explorer.icon, value: ChromatikTab.explorer) {
                NavigationStack {
                    ChromatikExplorerView(store: explorer, onOpen: openInspector)
                }
            }
            Tab(ChromatikTab.studio.rawValue, systemImage: ChromatikTab.studio.icon, value: ChromatikTab.studio) {
                NavigationStack {
                    ChromatikStudioView(initialCollection: collectionID)
                }
                .id(studioRouteID)
            }
            Tab(ChromatikTab.inspector.rawValue, systemImage: ChromatikTab.inspector.icon, value: ChromatikTab.inspector) {
                NavigationStack {
                    ChromatikInspectorView(file: inspectorFile, accessRoot: inspectorAccessRoot) { url in
                        Task { await explorer.rememberOpened(url) }
                    }
                    .id(routeID)
                }
            }
            Tab(ChromatikTab.tools.rawValue, systemImage: ChromatikTab.tools.icon, value: ChromatikTab.tools) {
                NavigationStack {
                    ChromatikToolsView(tool: selectedTool)
                }
                .id(toolsRouteID)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { workspaceBar }
        .background(appearance.palette.canvas)
        .environment(\.chromatikAppearance, appearance)
        .preferredColorScheme(appearance.scheme)
        .tint(appearance.palette.accent)
        .sheet(item: $activeSheet, onDismiss: didDismissSheet) { sheet in
            sheetContent(sheet)
                .environment(\.chromatikAppearance, appearance)
                .tint(appearance.palette.accent)
                .preferredColorScheme(appearance.scheme)
        }
        .task(id: tab) {
            if tab == .dashboard { await refreshInventory() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshInventory() } }
        }
        .alert("Couldn’t open file", isPresented: Binding(
            get: { openError != nil },
            set: { if !$0 { openError = nil } }
        )) {
            Button("OK", role: .cancel) { openError = nil }
        } message: {
            Text(openError ?? "")
        }
    }

    private var workspaceBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.forward.dottedline")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(appearance.palette.accent)
                    .accessibilityHidden(true)
                Text("CHROMATIK")
                    .font(.system(.subheadline, design: .monospaced, weight: .bold))
                    .tracking(1.8)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    activeSheet = .palette
                    Task { await refreshInventory() }
                } label: {
                    Label("Command Palette", systemImage: "command")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .keyboardShortcut("k", modifiers: .command)
                Button {
                    activeSheet = .settings
                } label: {
                    Label("Settings", systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            Divider()
        }
        .background(appearance.palette.panel)
        .overlay(alignment: .bottom) {
            if appearance == .classic {
                Rectangle()
                    .fill(appearance.palette.accent.opacity(0.45))
                    .frame(height: 2)
                    .allowsHitTesting(false)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var dashboard: some View {
        ChromatikDashboard(
            collections: collections,
            revisions: revisions,
            recentFiles: Array(explorer.recent.prefix(5)),
            inventoryError: inventoryError,
            onTab: { tab = $0 },
            onOpen: openBookmark,
            onCollection: openCollection,
            onRestore: { activeSheet = .restore },
            onLegacy: { activeSheet = .legacy }
        )
        .refreshable { await refreshInventory() }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: WorkspaceSheet) -> some View {
        switch sheet {
        case .palette:
            ChromatikCommandPalette(
                favorites: explorer.favorites,
                recents: explorer.recent,
                collections: collections
            ) { command in
                activeSheet = nil
                run(command)
            }
        case .settings:
            ChromatikSettings(appearance: $appearance) { destination in
                nextSheet = destination == .restore ? .restore : .legacy
                activeSheet = nil
            }
        case .restore:
            NavigationStack {
                ChromatikRestorationView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { activeSheet = nil }
                        }
                    }
            }
        case .legacy:
            ChromatikLegacyWorkspace { activeSheet = nil }
        }
    }

    private func run(_ command: ChromatikCommand) {
        switch command {
        case .tab(let selection): tab = selection
        case .tool(let tool):
            selectedTool = tool
            toolsRouteID = UUID()
            tab = .tools
        case .file(let bookmark): openBookmark(bookmark)
        case .collection(let collection): openCollection(collection)
        case .settings: nextSheet = .settings
        case .restore: nextSheet = .restore
        case .legacy: nextSheet = .legacy
        }
    }

    private func didDismissSheet() {
        if let destination = nextSheet {
            nextSheet = nil
            activeSheet = destination
        }
        Task { await refreshInventory() }
    }

    private func openCollection(_ collection: ChromatikCollectionLink) {
        collectionID = collection.id.uuidString
        studioRouteID = UUID()
        tab = .studio
    }

    private func openInspector(_ url: URL, _ accessRoot: URL?) {
        inspectorFile = url
        inspectorAccessRoot = accessRoot
        routeID = UUID()
        tab = .inspector
    }

    private func openBookmark(_ bookmark: ChromatikExplorerBookmark) {
        Task {
            do {
                let destination = try await explorer.resolve(bookmark)
                if destination.isDirectory {
                    explorer.navigate(to: destination)
                    tab = .explorer
                } else {
                    openInspector(destination.url, destination.accessRoot)
                    explorer.remember(destination)
                }
            } catch {
                openError = error.localizedDescription
            }
        }
    }

    private func refreshInventory() async {
        do {
            let store = ChromatikRestorationStore.shared
            let dialers = try await store.assets(in: .dialer)
            let wallpapers = try await store.assets(in: .wallpaper)
            let history = try await store.history()
            try Task.checkCancellation()
            collections = dialers.map {
                ChromatikCollectionLink(id: $0.id, name: $0.name, kind: "Dialer", icon: "circle.grid.3x3")
            } + wallpapers.map {
                ChromatikCollectionLink(id: $0.id, name: $0.name, kind: "Wallpaper", icon: "photo")
            }
            revisions = history.sorted { $0.date > $1.date }
            inventoryError = nil
        } catch is CancellationError {
        } catch {
            inventoryError = error.localizedDescription
        }
    }
}
