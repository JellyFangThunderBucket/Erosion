import Foundation
import Observation

nonisolated struct ChromatikExplorerBookmark: Codable, Identifiable, Sendable {
    fileprivate let root: ExplorerRoot
    fileprivate let components: [String]
    let isDirectory: Bool

    var id: String { url.path }
    var isUserPicked: Bool { root.kind == .external }
    var name: String { components.last ?? root.name }
    var url: URL { components.reduce(root.url) { $0.appendingPathComponent($1) } }

    fileprivate var canPersist: Bool { root.kind != .external || root.bookmarkData != nil }
}

nonisolated struct ChromatikExplorerDestination: Hashable, Sendable {
    fileprivate let root: ExplorerRoot
    let components: [String]
    let isDirectory: Bool

    var url: URL { bookmark.url }
    var accessRoot: URL? { root.kind == .external ? root.url : nil }
    var rootName: String { root.name }
    var bookmark: ChromatikExplorerBookmark {
        .init(root: root, components: components, isDirectory: isDirectory)
    }

    func child(_ name: String, isDirectory: Bool) -> Self {
        .init(root: root, components: components + [name], isDirectory: isDirectory)
    }

    func ancestor(at depth: Int) -> Self {
        .init(root: root, components: Array(components.prefix(depth)), isDirectory: true)
    }

    func accessing<T>(_ operation: (URL) throws -> T) throws -> T {
        let scope = accessRoot
        let didStart = scope?.startAccessingSecurityScopedResource() ?? false
        defer { if didStart { scope?.stopAccessingSecurityScopedResource() } }

        let requested = url
        let expected = components.reduce(root.url.resolvingSymlinksInPath()) { base, name in
            base.appendingPathComponent(name)
        }
        guard requested.resolvingSymlinksInPath().path == expected.standardizedFileURL.path else {
            throw ExplorerAccessError.symbolicLink
        }
        let values = try requested.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        guard values.isSymbolicLink != true else { throw ExplorerAccessError.symbolicLink }
        let expectedType = isDirectory ? values.isDirectory : values.isRegularFile
        guard expectedType == true else { throw ExplorerAccessError.changedType }
        return try operation(requested)
    }
}

nonisolated fileprivate struct ExplorerRoot: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case documents, caches, bundle, external
    }

    let kind: Kind
    let url: URL
    let bookmarkData: Data?

    var name: String {
        switch kind {
        case .documents: "Documents"
        case .caches: "Caches"
        case .bundle: "App Resources"
        case .external: url.lastPathComponent
        }
    }

    static func local(_ kind: Kind) -> Self? {
        switch kind {
        case .documents: .init(kind: kind, url: .documentsDirectory, bookmarkData: nil)
        case .caches: .init(kind: kind, url: .cachesDirectory, bookmarkData: nil)
        case .bundle: .init(kind: kind, url: Bundle.main.bundleURL, bookmarkData: nil)
        case .external: nil
        }
    }

    static func external(_ url: URL) -> Self {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        let data = try? url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil
        )
        return .init(kind: .external, url: url, bookmarkData: data)
    }

    func resolved() throws -> Self {
        if let local = Self.local(kind) { return local }
        guard let bookmarkData else { return self }
        var stale = false
        let resolved = try URL(
            resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &stale
        )
        if stale { return Self.external(resolved) }
        return .init(kind: kind, url: resolved, bookmarkData: bookmarkData)
    }

    func relativeComponents(of item: URL) -> [String]? {
        let rootPath = url.standardizedFileURL.pathComponents
        let itemPath = item.standardizedFileURL.pathComponents
        guard itemPath.starts(with: rootPath) else { return nil }
        return Array(itemPath.dropFirst(rootPath.count))
    }
}

nonisolated enum ExplorerAccessError: LocalizedError {
    case symbolicLink
    case changedType
    case invalidBookmark

    var errorDescription: String? {
        switch self {
        case .symbolicLink: "Explorer does not follow symbolic links."
        case .changedType: "The item is no longer a regular file or folder of the expected type."
        case .invalidBookmark: "The saved location is invalid. Select it again in Files."
        }
    }
}

@MainActor
@Observable
final class ChromatikExplorerStore {
    private(set) var current: ChromatikExplorerDestination
    private(set) var favorites: [ChromatikExplorerBookmark]
    private(set) var recent: [ChromatikExplorerBookmark]
    private var pickedFolders: [ChromatikExplorerBookmark]

    private static let favoritesKey = "chromatik.explorer.favorites"
    private static let recentKey = "chromatik.explorer.recent"
    private static let foldersKey = "chromatik.explorer.locations"

    var locations: [ChromatikExplorerBookmark] {
        let standard = ExplorerRoot.Kind.allCases.compactMap(ExplorerRoot.local).map {
            ChromatikExplorerBookmark(root: $0, components: [], isDirectory: true)
        }
        return standard + pickedFolders
    }

    init() {
        let documents = ExplorerRoot(kind: .documents, url: .documentsDirectory, bookmarkData: nil)
        current = .init(root: documents, components: [], isDirectory: true)
        favorites = Self.load(Self.favoritesKey)
        recent = Self.load(Self.recentKey)
        pickedFolders = Self.load(Self.foldersKey)
    }

    func resolve(_ bookmark: ChromatikExplorerBookmark) async throws -> ChromatikExplorerDestination {
        try await Task.detached(priority: .userInitiated) {
            guard bookmark.components.allSatisfy({ name in
                !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
            }) else { throw ExplorerAccessError.invalidBookmark }
            let root = try bookmark.root.resolved()
            let destination = ChromatikExplorerDestination(
                root: root, components: bookmark.components, isDirectory: bookmark.isDirectory
            )
            try destination.accessing { _ in }
            return destination
        }.value
    }

    func navigate(to destination: ChromatikExplorerDestination) {
        guard destination.isDirectory else { return }
        current = destination
    }

    func addFolder(_ url: URL) async throws {
        let destination = try await Task.detached(priority: .userInitiated) {
            let root = ExplorerRoot.external(url)
            let destination = ChromatikExplorerDestination(root: root, components: [], isDirectory: true)
            try destination.accessing { _ in }
            return destination
        }.value
        pickedFolders.removeAll { $0.id == destination.bookmark.id }
        pickedFolders.insert(destination.bookmark, at: 0)
        if pickedFolders.count > 16 { pickedFolders.removeLast(pickedFolders.count - 16) }
        Self.save(pickedFolders, key: Self.foldersKey)
        navigate(to: destination)
    }

    func removeLocation(_ item: ChromatikExplorerBookmark) {
        guard item.root.kind == .external else { return }
        pickedFolders.removeAll { $0.id == item.id }
        Self.save(pickedFolders, key: Self.foldersKey)
    }

    func toggleFavorite(_ destination: ChromatikExplorerDestination) {
        let bookmark = destination.bookmark
        if favorites.contains(where: { $0.id == bookmark.id }) {
            removeFavorite(bookmark)
        } else {
            addFavorites([destination])
        }
    }

    func addFavorites(_ destinations: [ChromatikExplorerDestination]) {
        for destination in destinations {
            let bookmark = destination.bookmark
            if !favorites.contains(where: { $0.id == bookmark.id }) {
                favorites.append(bookmark)
            }
        }
        Self.save(favorites, key: Self.favoritesKey)
    }

    func removeFavorite(_ item: ChromatikExplorerBookmark) {
        favorites.removeAll { $0.id == item.id }
        Self.save(favorites, key: Self.favoritesKey)
    }

    func removeRecent(_ item: ChromatikExplorerBookmark) {
        recent.removeAll { $0.id == item.id }
        Self.save(recent, key: Self.recentKey)
    }

    func rememberOpened(_ url: URL, accessRoot: URL? = nil) async {
        guard url.isFileURL else { return }
        let currentRoot = current.root
        let destination = await Task.detached(priority: .utility) { () -> ChromatikExplorerDestination? in
            let root: ExplorerRoot
            if let accessRoot {
                root = currentRoot.url == accessRoot ? currentRoot : ExplorerRoot.external(accessRoot)
            } else if currentRoot.kind != .external, currentRoot.relativeComponents(of: url) != nil {
                root = currentRoot
            } else if let local = ExplorerRoot.Kind.allCases.compactMap(ExplorerRoot.local).first(where: {
                $0.relativeComponents(of: url) != nil
            }) {
                root = local
            } else {
                root = ExplorerRoot.external(url)
            }
            guard let components = root.relativeComponents(of: url) else { return nil }
            return ChromatikExplorerDestination(root: root, components: components, isDirectory: false)
        }.value
        if let destination { remember(destination) }
    }

    func remember(_ destination: ChromatikExplorerDestination) {
        guard !destination.isDirectory else { return }
        let bookmark = destination.bookmark
        recent.removeAll { $0.id == bookmark.id }
        recent.insert(bookmark, at: 0)
        if recent.count > 24 { recent.removeLast(recent.count - 24) }
        Self.save(recent, key: Self.recentKey)
    }

    private static func load(_ key: String) -> [ChromatikExplorerBookmark] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ChromatikExplorerBookmark].self, from: data)) ?? []
    }

    private static func save(_ bookmarks: [ChromatikExplorerBookmark], key: String) {
        guard let data = try? JSONEncoder().encode(bookmarks.filter(\.canPersist)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
