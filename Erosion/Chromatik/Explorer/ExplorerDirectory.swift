import Foundation
import UniformTypeIdentifiers

nonisolated enum ExplorerEntryKind: String, Sendable {
    case directory = "Folder"
    case file = "File"
    case symbolicLink = "Symbolic link"
    case other = "Other item"

    var symbol: String {
        switch self {
        case .directory: "folder"
        case .file: "doc"
        case .symbolicLink: "arrow.up.right.square"
        case .other: "questionmark.square"
        }
    }
}

nonisolated struct ExplorerEntry: Identifiable, Sendable {
    let destination: ChromatikExplorerDestination
    let kind: ExplorerEntryKind
    let type: UTType?
    let bytes: Int64?
    let creationDate: Date?
    let modificationDate: Date?
    let hidden: Bool
    let readable: Bool?
    let issue: ExplorerIssue?

    var id: URL { destination.url }
    var name: String { destination.components.last ?? destination.rootName }
    var typeName: String { type?.localizedDescription ?? kind.rawValue }
    var isAccessible: Bool { issue == nil && readable != false && (kind == .file || kind == .directory) }

    var symbol: String {
        if issue?.isDenied == true || readable == false { return "lock" }
        if kind == .file, let type {
            if type.conforms(to: .image) { return "photo" }
            if type.conforms(to: .text) { return "doc.text" }
            if type.conforms(to: .archive) { return "archivebox" }
            if type.conforms(to: .audio) { return "waveform" }
            if type.conforms(to: .movie) { return "film" }
        }
        return kind.symbol
    }
}

nonisolated struct ExplorerIssue: Sendable {
    let message: String
    let isDenied: Bool

    init(_ error: any Error) {
        let nsError = error as NSError
        let errors = [nsError, nsError.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
        isDenied = errors.contains {
            ($0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileReadNoPermission.rawValue) ||
            ($0.domain == NSPOSIXErrorDomain &&
                ($0.code == Int(POSIXErrorCode.EACCES.rawValue) || $0.code == Int(POSIXErrorCode.EPERM.rawValue)))
        }
        message = error.localizedDescription
    }
}

nonisolated enum ExplorerDirectoryState: Sendable {
    case loading
    case loaded(entries: [ExplorerEntry], capped: Bool)
    case failed(ExplorerIssue)
}

nonisolated enum ExplorerSort: String, CaseIterable, Sendable {
    case name = "Name"
    case date = "Modified"
    case size = "Size"
    case type = "Type"
}

nonisolated enum ExplorerFilter: String, CaseIterable, Sendable {
    case all = "All types"
    case folders = "Folders"
    case text = "Text and code"
    case images = "Images"
    case archives = "Archives"
    case databases = "Databases"

    func includes(_ entry: ExplorerEntry) -> Bool {
        if entry.kind == .directory { return true }
        switch self {
        case .all: return true
        case .folders: return false
        case .text:
            let ext = entry.destination.url.pathExtension.lowercased()
            return entry.type?.conforms(to: .text) == true || ["json", "plist", "swift", "css", "js"].contains(ext)
        case .images: return entry.type?.conforms(to: .image) == true
        case .archives: return entry.type?.conforms(to: .archive) == true
        case .databases:
            return ["db", "db3", "sqlite", "sqlite3"].contains(entry.destination.url.pathExtension.lowercased())
        }
    }
}

nonisolated struct ExplorerPresentation: Hashable, Sendable {
    let revision: UUID
    let query: String
    let sort: ExplorerSort
    let ascending: Bool
    let filter: ExplorerFilter
    let showHidden: Bool
}

nonisolated enum ExplorerOutlineItem: Identifiable, Sendable {
    case entry(ExplorerEntry, depth: Int)
    case status(URL, ExplorerIssue?, depth: Int)
    case empty(URL, depth: Int)
    case more(URL, remaining: Int, depth: Int)
    case limit(URL, depth: Int)

    var id: String {
        switch self {
        case let .entry(entry, _): "entry:" + entry.id.path
        case let .status(url, _, _): "status:" + url.path
        case let .empty(url, _): "empty:" + url.path
        case let .more(url, _, _): "more:" + url.path
        case let .limit(url, _): "limit:" + url.path
        }
    }
}

nonisolated struct ExplorerFileAttributes: Sendable {
    let permissions: String?
    let owner: String?
    let group: String?
}

nonisolated enum ExplorerDirectoryReader {
    static let pageLength = 120
    static let directoryLimit = 50_000
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .contentTypeKey,
        .fileSizeKey, .creationDateKey, .contentModificationDateKey, .isHiddenKey, .isReadableKey
    ]

    static func load(_ destination: ChromatikExplorerDestination) async throws -> ExplorerDirectoryState {
        let work = Task.detached(priority: .userInitiated) {
            try destination.accessing { folder -> ExplorerDirectoryState in
                let urls = try FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: Array(keys)
                )
                var entries: [ExplorerEntry] = []
                entries.reserveCapacity(min(urls.count, directoryLimit))
                for url in urls.prefix(directoryLimit) {
                    try Task.checkCancellation()
                    entries.append(readEntry(url, in: destination))
                }
                return .loaded(entries: entries, capped: urls.count > directoryLimit)
            }
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    static func attributes(_ item: ExplorerEntry) async throws -> ExplorerFileAttributes {
        try await Task.detached(priority: .userInitiated) {
            try item.destination.accessing { url in
                let values = try FileManager.default.attributesOfItem(atPath: url.path)
                let permissions = (values[.posixPermissions] as? NSNumber).map {
                    String(format: "%04o", $0.uint32Value)
                }
                return ExplorerFileAttributes(
                    permissions: permissions,
                    owner: values[.ownerAccountName] as? String,
                    group: values[.groupOwnerAccountName] as? String
                )
            }
        }.value
    }

    static func outline(
        root: URL, directories: [URL: ExplorerDirectoryState], expanded: Set<URL>,
        pages: [URL: Int], presentation: ExplorerPresentation
    ) async throws -> [ExplorerOutlineItem] {
        let work = Task.detached(priority: .userInitiated) {
            var items: [ExplorerOutlineItem] = []
            try append(
                root, depth: 0, directories: directories, expanded: expanded, pages: pages,
                presentation: presentation, items: &items
            )
            return items
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func append(
        _ url: URL, depth: Int, directories: [URL: ExplorerDirectoryState], expanded: Set<URL>,
        pages: [URL: Int], presentation: ExplorerPresentation, items: inout [ExplorerOutlineItem]
    ) throws {
        try Task.checkCancellation()
        switch directories[url] ?? .loading {
        case .loading:
            items.append(.status(url, nil, depth: depth))
        case .failed(let issue):
            items.append(.status(url, issue, depth: depth))
        case .loaded(let entries, let capped):
            let matching = entries.filter { entry in
                (presentation.showHidden || !entry.hidden) && presentation.filter.includes(entry) &&
                    (presentation.query.isEmpty || entry.name.localizedStandardContains(presentation.query))
            }
            try Task.checkCancellation()
            let sorted = matching.sorted { lhs, rhs in
                if (lhs.kind == .directory) != (rhs.kind == .directory) {
                    return lhs.kind == .directory
                }
                let comparison = compare(lhs, rhs, by: presentation.sort)
                return presentation.ascending ? comparison == .orderedAscending : comparison == .orderedDescending
            }
            if sorted.isEmpty { items.append(.empty(url, depth: depth)) }

            let minimum = pages[url] ?? pageLength
            for entry in sorted.prefix(minimum) {
                try Task.checkCancellation()
                items.append(.entry(entry, depth: depth))
                if expanded.contains(entry.id) {
                    try append(
                        entry.id, depth: depth + 1, directories: directories, expanded: expanded,
                        pages: pages, presentation: presentation, items: &items
                    )
                }
            }
            if sorted.count > minimum {
                items.append(.more(url, remaining: sorted.count - minimum, depth: depth))
            }
            if capped { items.append(.limit(url, depth: depth)) }
        }
    }

    private static func compare(_ lhs: ExplorerEntry, _ rhs: ExplorerEntry, by sort: ExplorerSort) -> ComparisonResult {
        let comparison: ComparisonResult
        switch sort {
        case .name:
            comparison = .orderedSame
        case .date:
            comparison = (lhs.modificationDate ?? .distantPast).compare(rhs.modificationDate ?? .distantPast)
        case .size:
            let left = lhs.bytes ?? -1
            let right = rhs.bytes ?? -1
            if left == right { comparison = .orderedSame }
            else { comparison = left < right ? .orderedAscending : .orderedDescending }
        case .type:
            comparison = lhs.typeName.localizedStandardCompare(rhs.typeName)
        }
        if comparison != .orderedSame { return comparison }
        return lhs.name.localizedStandardCompare(rhs.name)
    }

    private static func readEntry(_ url: URL, in folder: ChromatikExplorerDestination) -> ExplorerEntry {
        do {
            let values = try url.resourceValues(forKeys: keys)
            let kind: ExplorerEntryKind
            if values.isSymbolicLink == true { kind = .symbolicLink }
            else if values.isDirectory == true { kind = .directory }
            else if values.isRegularFile == true { kind = .file }
            else { kind = .other }
            return ExplorerEntry(
                destination: folder.child(url.lastPathComponent, isDirectory: kind == .directory), kind: kind,
                type: values.contentType, bytes: kind == .file ? values.fileSize.map { Int64($0) } : nil,
                creationDate: values.creationDate, modificationDate: values.contentModificationDate,
                hidden: values.isHidden ?? url.lastPathComponent.hasPrefix("."),
                readable: values.isReadable, issue: nil
            )
        } catch {
            return ExplorerEntry(
                destination: folder.child(url.lastPathComponent, isDirectory: false), kind: .other,
                type: nil, bytes: nil, creationDate: nil, modificationDate: nil,
                hidden: url.lastPathComponent.hasPrefix("."), readable: nil, issue: ExplorerIssue(error)
            )
        }
    }
}
