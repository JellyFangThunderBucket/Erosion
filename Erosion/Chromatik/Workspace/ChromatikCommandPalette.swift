import SwiftUI

enum ChromatikCommand {
    case tab(ChromatikTab)
    case tool(ChromatikTool)
    case file(ChromatikExplorerBookmark)
    case collection(ChromatikCollectionLink)
    case settings
    case restore
    case legacy
}

private struct CommandResult: Identifiable {
    let id: String
    let title: String
    let icon: String
    let keywords: String
    let action: ChromatikCommand

    func matches(_ terms: [Substring]) -> Bool {
        let text = "\(title) \(keywords)"
        return terms.allSatisfy { text.localizedStandardContains(String($0)) }
    }
}

private struct CommandCategory: Identifiable {
    let title: String
    let entries: [CommandResult]
    var id: String { title }
}

struct ChromatikCommandPalette: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.chromatikAppearance) private var appearance
    @FocusState private var searching: Bool
    @State private var query = ""

    let favorites: [ChromatikExplorerBookmark]
    let recents: [ChromatikExplorerBookmark]
    let collections: [ChromatikCollectionLink]
    let onRun: (ChromatikCommand) -> Void

    private var matches: [CommandCategory] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return categories.compactMap { category in
            let entries = category.entries.filter { $0.matches(terms) }
            return entries.isEmpty ? nil : CommandCategory(title: category.title, entries: entries)
        }
    }

    private var categories: [CommandCategory] {
        [
            CommandCategory(title: "Sections", entries: ChromatikTab.allCases.map {
                CommandResult(id: $0.rawValue, title: $0.rawValue, icon: $0.icon, keywords: "section", action: .tab($0))
            }),
            CommandCategory(title: "Tools", entries: ChromatikTool.allCases.map {
                CommandResult(id: $0.rawValue, title: $0.name, icon: $0.icon, keywords: "tool utility", action: .tool($0))
            }),
            CommandCategory(title: "Favorite files", entries: favorites.map(fileResult)),
            CommandCategory(title: "Recent files", entries: recents.map(fileResult)),
            CommandCategory(title: "Theme collections", entries: collections.map {
                CommandResult(id: $0.id.uuidString, title: $0.name, icon: $0.icon, keywords: "theme collection \($0.kind)",
                              action: .collection($0))
            }),
            CommandCategory(title: "Settings", entries: [
                CommandResult(id: "appearance", title: "Settings", icon: "gearshape",
                              keywords: "appearance dark light classic theme acknowledgements", action: .settings),
                CommandResult(id: "restore", title: "Backup & Restore", icon: "clock.arrow.circlepath",
                              keywords: "revision history", action: .restore),
                CommandResult(id: "erosion", title: "Erosion Customization", icon: "gearshape.2",
                              keywords: "upstream posterboard dialer device", action: .legacy)
            ])
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
                ForEach(matches) { group in
                    Section(group.title) {
                        ForEach(group.entries) { entry in
                            Button {
                                onRun(entry.action)
                            } label: {
                                Label(entry.title, systemImage: entry.icon)
                            }
                        }
                    }
                    .listRowBackground(appearance.palette.panel)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search commands", text: $query)
                        .focused($searching)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit {
                            if let first = matches.first?.entries.first { onRun(first.action) }
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Label("Clear search", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        }
                    }
                }
                .padding(12)
                .background(appearance.palette.panel)
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Command Palette")
            .navigationBarTitleDisplayMode(.inline)
            .chromatikWorkspace()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .defaultFocus($searching, true)
        }
    }

    private func fileResult(_ file: ChromatikExplorerBookmark) -> CommandResult {
        CommandResult(id: String(describing: file.id), title: file.name, icon: file.isDirectory ? "folder" : "doc",
                      keywords: "file folder", action: .file(file))
    }
}
