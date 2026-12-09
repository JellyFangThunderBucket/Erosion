import Foundation

nonisolated struct ChromatikAsset: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case dialer
        case wallpaper

        var label: String {
            switch self {
            case .dialer: "Dialer theme"
            case .wallpaper: "Wallpaper collection"
            }
        }
    }

    let kind: Kind
    let id: UUID
}

nonisolated struct ChromatikStoredAsset: Identifiable, Sendable {
    let asset: ChromatikAsset
    let name: String
    let modified: Date
    let byteCount: Int
    let metadata: Data?
    let thumbnail: Data?

    var id: UUID { asset.id }
}

nonisolated struct ChromatikRevision: Identifiable, Sendable {
    enum Action: String, Codable, Sendable {
        case created, updated, deleted, restored

        var title: String { rawValue.capitalized }
    }

    let id: UUID
    let date: Date
    let name: String
    let asset: ChromatikAsset
    let action: Action
    let canRestore: Bool
}

nonisolated struct ChromatikRevisionComparison: Sendable {
    struct Version: Sendable {
        let name: String
        let byteCount: Int
        let thumbnail: Data?
    }

    let before: Version?
    let after: Version?
}

nonisolated enum ChromatikRestorationError: LocalizedError {
    case emptyName, sizeLimit, invalidLocation, unreadableHistory, missingRevision, missingSnapshot, missingAsset

    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a name between 1 and 120 characters."
        case .sizeLimit: "A collection, its metadata, or its thumbnail exceeds the storage limit."
        case .invalidLocation: "A Studio storage item has an unexpected file type."
        case .unreadableHistory: "The Studio history index is unreadable. Its data has been preserved."
        case .missingRevision: "This change is no longer available in Studio history."
        case .missingSnapshot: "A saved version is missing or incomplete. The change was stopped."
        case .missingAsset: "This collection is no longer present in Studio."
        }
    }
}

/// Serializes mutations to app-owned documents. The journal points to immutable files;
/// changing the active version only replaces the journal, even when restoring several assets.
actor ChromatikRestorationStore {
    static let shared = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return ChromatikRestorationStore(root: support.appendingPathComponent("CHROMATIK-Studio", isDirectory: true))
    }()
    static let maximumAssetBytes = 128 * 1024 * 1024

    private let root: URL
    private var snapshotFolder: URL { root.appendingPathComponent("Versions", isDirectory: true) }
    private var journalURL: URL { root.appendingPathComponent("History.json") }

    init(root: URL) {
        self.root = root
    }

    func assets(in kind: ChromatikAsset.Kind) throws -> [ChromatikStoredAsset] {
        let index = try loadIndex()
        return index.current.compactMap { asset, current in
            guard asset.kind == kind, let version = index.journal.versions[current.version] else { return nil }
            return ChromatikStoredAsset(
                asset: asset, name: version.name, modified: current.date,
                byteCount: version.byteCount, metadata: version.metadata, thumbnail: version.thumbnail
            )
        }.sorted {
            if $0.modified == $1.modified { return $0.id.uuidString < $1.id.uuidString }
            return $0.modified > $1.modified
        }
    }

    func read(_ asset: ChromatikAsset) throws -> Data? {
        let index = try loadIndex()
        guard let current = index.current[asset], let version = index.journal.versions[current.version] else { return nil }
        let url = try locate(version)
        return try Data(contentsOf: url)
    }

    func save(
        _ data: Data, to asset: ChromatikAsset, name: String, metadata: Data? = nil, preview: Data? = nil
    ) throws {
        let trimmedName = try cleanName(name)
        guard data.count <= Self.maximumAssetBytes, (metadata?.count ?? 0) <= 64 * 1024,
              (preview?.count ?? 0) <= 128 * 1024 else { throw ChromatikRestorationError.sizeLimit }
        var index = try loadIndex()
        let before = index.current[asset]?.version
        if let before, let version = index.journal.versions[before] {
            let existing = try locate(version)
            if version.byteCount == data.count, try Data(contentsOf: existing, options: .mappedIfSafe) == data {
                if version.name != trimmedName || version.metadata != metadata || version.thumbnail != preview {
                    var updated = version
                    updated.name = trimmedName
                    updated.metadata = metadata
                    updated.thumbnail = preview
                    try commitUpdate(updated, replacing: before, index: &index)
                }
                return
            }
        }

        let after = UUID()
        let destination = snapshotURL(for: after)
        guard try attributes(at: destination) == nil else { throw ChromatikRestorationError.invalidLocation }
        try data.write(to: destination, options: .atomic)
        index.journal.versions[after] = Version(
            asset: asset, blob: after, name: trimmedName, byteCount: data.count, metadata: metadata, thumbnail: preview
        )
        index.journal.events.append(Event(asset: asset, action: before == nil ? .created : .updated, before: before, after: after))
        do {
            try commit(index.journal)
        } catch {
            if let persisted = try? loadIndex(), persisted.journal.versions[after] == nil {
                try? FileManager.default.removeItem(at: destination)
            }
            throw error
        }
    }

    func rename(_ asset: ChromatikAsset, to name: String) throws {
        let trimmedName = try cleanName(name)
        var index = try loadIndex()
        guard let current = index.current[asset], var version = index.journal.versions[current.version] else {
            throw ChromatikRestorationError.missingAsset
        }
        guard version.name != trimmedName else { return }
        _ = try locate(version)
        version.name = trimmedName
        try commitUpdate(version, replacing: current.version, index: &index)
    }

    func remove(_ asset: ChromatikAsset) throws {
        var index = try loadIndex()
        guard let current = index.current[asset], let version = index.journal.versions[current.version] else { return }
        _ = try locate(version)
        index.journal.events.append(Event(asset: asset, action: .deleted, before: current.version, after: nil))
        try commit(index.journal)
    }

    func history() throws -> [ChromatikRevision] {
        let index = try loadIndex()
        return index.journal.events.reversed().map { event in
            let version = (event.after ?? event.before).flatMap { index.journal.versions[$0] }
            return ChromatikRevision(
                id: event.id, date: event.date, name: version?.name ?? event.asset.kind.label,
                asset: event.asset, action: event.action, canRestore: index.current[event.asset]?.version != event.before
            )
        }
    }

    func comparison(for id: UUID) throws -> ChromatikRevisionComparison {
        let index = try loadIndex()
        guard let event = index.journal.events.first(where: { $0.id == id }) else {
            throw ChromatikRestorationError.missingRevision
        }
        func details(_ id: UUID?) -> ChromatikRevisionComparison.Version? {
            guard let id, let version = index.journal.versions[id] else { return nil }
            return .init(name: version.name, byteCount: version.byteCount, thumbnail: version.thumbnail)
        }
        return .init(before: details(event.before), after: details(event.after))
    }

    @discardableResult
    func restoreBefore(_ id: UUID) throws -> Bool {
        var index = try loadIndex()
        guard let event = index.journal.events.first(where: { $0.id == id }) else {
            throw ChromatikRestorationError.missingRevision
        }
        guard try appendRestoration(of: event.asset, to: event.before, index: &index) else { return false }
        try commit(index.journal)
        return true
    }

    func restorableOriginalCount() throws -> Int {
        let index = try loadIndex()
        return index.originals.filter { index.current[$0.key]?.version != $0.value }.count
    }

    @discardableResult
    func restoreAllOriginals() throws -> Int {
        var index = try loadIndex()
        var count = 0
        let originals = index.originals.sorted { $0.key.id.uuidString < $1.key.id.uuidString }
        for (asset, original) in originals {
            if try appendRestoration(of: asset, to: original, index: &index) { count += 1 }
        }
        if count > 0 { try commit(index.journal) }
        return count
    }

    private func appendRestoration(of asset: ChromatikAsset, to target: UUID?, index: inout Index) throws -> Bool {
        let current = index.current[asset]?.version
        guard current != target else { return false }
        for id in [current, target].compactMap({ $0 }) {
            guard let version = index.journal.versions[id] else { throw ChromatikRestorationError.missingSnapshot }
            _ = try locate(version)
        }
        index.journal.events.append(Event(asset: asset, action: .restored, before: current, after: target))
        return true
    }

    private func commitUpdate(_ version: Version, replacing previous: UUID, index: inout Index) throws {
        let newID = UUID()
        index.journal.versions[newID] = version
        index.journal.events.append(Event(asset: version.asset, action: .updated, before: previous, after: newID))
        try commit(index.journal)
    }

    private func cleanName(_ name: String) throws -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= 120 else { throw ChromatikRestorationError.emptyName }
        return trimmedName
    }

    private func loadIndex() throws -> Index {
        try ensureDirectory(at: root)
        try ensureDirectory(at: snapshotFolder)
        guard let values = try attributes(at: journalURL) else { return Index() }
        guard values[.type] as? FileAttributeType == .typeRegular else { throw ChromatikRestorationError.invalidLocation }
        let journal: Journal
        do {
            journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: journalURL))
        } catch {
            throw ChromatikRestorationError.unreadableHistory
        }
        guard journal.schema == 1 else { throw ChromatikRestorationError.unreadableHistory }
        var index = Index(journal: journal)
        var ids = Set<UUID>()
        for event in journal.events {
            guard ids.insert(event.id).inserted, index.current[event.asset]?.version == event.before,
                  event.before != event.after else { throw ChromatikRestorationError.unreadableHistory }
            if let version = event.after {
                guard journal.versions[version]?.asset == event.asset else { throw ChromatikRestorationError.unreadableHistory }
                index.current[event.asset] = Current(version: version, date: event.date)
                if index.originals[event.asset] == nil { index.originals[event.asset] = version }
            } else {
                index.current.removeValue(forKey: event.asset)
            }
        }
        return index
    }

    private func commit(_ journal: Journal) throws {
        let data = try JSONEncoder().encode(journal)
        try data.write(to: journalURL, options: .atomic)
    }

    private func ensureDirectory(at url: URL) throws {
        if let values = try attributes(at: url) {
            guard values[.type] as? FileAttributeType == .typeDirectory else {
                throw ChromatikRestorationError.invalidLocation
            }
        } else {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func snapshotURL(for version: UUID) -> URL {
        snapshotFolder.appendingPathComponent(version.uuidString).appendingPathExtension("asset")
    }

    private func locate(_ version: Version) throws -> URL {
        let url = snapshotURL(for: version.blob)
        guard let values = try attributes(at: url) else { throw ChromatikRestorationError.missingSnapshot }
        guard values[.type] as? FileAttributeType == .typeRegular else { throw ChromatikRestorationError.invalidLocation }
        guard let size = values[.size] as? NSNumber, size.intValue == version.byteCount else {
            throw ChromatikRestorationError.missingSnapshot
        }
        return url
    }

    private func attributes(at url: URL) throws -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private struct Version: Codable, Sendable {
        let asset: ChromatikAsset
        let blob: UUID
        var name: String
        let byteCount: Int
        var metadata: Data?
        var thumbnail: Data?
    }

    private struct Event: Codable, Sendable {
        var id = UUID()
        var date = Date()
        let asset: ChromatikAsset
        let action: ChromatikRevision.Action
        let before: UUID?
        let after: UUID?
    }

    private struct Journal: Codable, Sendable {
        var schema = 1
        var versions: [UUID: Version] = [:]
        var events: [Event] = []
    }

    private struct Current: Sendable {
        let version: UUID
        let date: Date
    }

    private struct Index: Sendable {
        var journal = Journal()
        var current: [ChromatikAsset: Current] = [:]
        var originals: [ChromatikAsset: UUID] = [:]
    }
}
