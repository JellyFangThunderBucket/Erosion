import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(CArchive)
import CArchive
#endif

/// Reads archives without letting libarchive write to the filesystem.
nonisolated enum ChromatikZIP {
    struct Entry: Sendable, Equatable, Identifiable {
        let path: String
        let size: Int64
        let isDirectory: Bool

        var id: String { path }
    }

    enum Failure: LocalizedError {
        case invalidArchive
        case unsafePath
        case duplicatePath
        case unsupportedEntry
        case tooLarge
        case existingDestination
        case inaccessibleDestination
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .invalidArchive: "The archive is invalid, damaged, or uses an unsupported format."
            case .unsafePath: "The archive contains an unsafe file path."
            case .duplicatePath: "The archive contains conflicting file paths."
            case .unsupportedEntry: "Archive entries must be regular files or directories and must be unencrypted."
            case .tooLarge: "The archive exceeds the supported size, path depth, or entry count."
            case .existingDestination: "An item with that name already exists at the destination."
            case .inaccessibleDestination: "The extraction destination is unavailable."
            case .writeFailed: "The ZIP archive could not be written."
            }
        }
    }

    private static let entryLimit = 4_096
    private static let memberSizeLimit: Int64 = 256 * 1_024 * 1_024
    private static let totalSizeLimit: Int64 = 512 * 1_024 * 1_024

    static func inspect(_ url: URL, allowTar: Bool = false) throws -> [Entry] {
        try read(url, allowTar: allowTar)
    }

    static func extract(_ url: URL, to destination: URL, allowTar: Bool = false) throws {
        let manager = FileManager.default
        let existingDestination = pathExists(destination)
        if existingDestination {
            let info = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else {
                throw Failure.inaccessibleDestination
            }
        }

        let parent = existingDestination ? destination : destination.deletingLastPathComponent()
        let stage = parent.appendingPathComponent(".chromatik-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: stage) }

        _ = try read(url, allowTar: allowTar, into: stage)
        try Task.checkCancellation()

        if !existingDestination {
            try manager.moveItem(at: stage, to: destination)
            return
        }

        let children = try manager.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil)
        guard children.allSatisfy({ !pathExists(destination.appendingPathComponent($0.lastPathComponent)) }) else {
            throw Failure.existingDestination
        }

        var moved: [URL] = []
        do {
            for child in children {
                let target = destination.appendingPathComponent(child.lastPathComponent)
                try manager.moveItem(at: child, to: target)
                moved.append(target)
            }
        } catch {
            for target in moved.reversed() {
                try? manager.moveItem(at: target, to: stage.appendingPathComponent(target.lastPathComponent))
            }
            throw error
        }
    }

    static func write(_ files: [String: Data], to destination: URL) throws {
        guard !files.isEmpty, files.count <= entryLimit else { throw Failure.tooLarge }
        var index = PathIndex()
        var total: Int64 = 0
        for (name, data) in files {
            let path = try checkedPath(name, directory: false)
            try index.insert(path, directory: false)
            try checkSize(Int64(data.count), total: &total)
        }

        let manager = FileManager.default
        guard !pathExists(destination) else { throw Failure.existingDestination }
        let stage = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: stage) }
        let archiveURL = stage.appendingPathComponent("archive.zip")
        guard let writer = archive_write_new() else { throw Failure.writeFailed }
        defer { archive_write_free(writer) }

        guard archive_write_set_format_zip(writer) == ARCHIVE_OK,
              archiveURL.withUnsafeFileSystemRepresentation({
                  archive_write_open_filename(writer, $0)
              }) == ARCHIVE_OK else { throw Failure.writeFailed }

        for name in files.keys.sorted() {
            try Task.checkCancellation()
            guard let data = files[name], let item = archive_entry_new() else { throw Failure.writeFailed }
            defer { archive_entry_free(item) }
            let path = try checkedPath(name, directory: false)
            path.withCString { archive_entry_set_pathname_utf8(item, $0) }
            archive_entry_set_filetype(item, CUnsignedInt(AE_IFREG))
            archive_entry_set_perm(item, 0o600)
            archive_entry_set_size(item, Int64(data.count))
            guard archive_write_header(writer, item) == ARCHIVE_OK else { throw Failure.writeFailed }
            try data.withUnsafeBytes { bytes in
                var written = 0
                while written < bytes.count {
                    let count = archive_write_data(writer, bytes.baseAddress?.advanced(by: written), bytes.count - written)
                    guard count > 0 else { throw Failure.writeFailed }
                    written += count
                }
            }
            guard archive_write_finish_entry(writer) == ARCHIVE_OK else { throw Failure.writeFailed }
        }

        guard archive_write_close(writer) == ARCHIVE_OK else { throw Failure.writeFailed }
        try manager.moveItem(at: archiveURL, to: destination)
    }

    private static func read(_ url: URL, allowTar: Bool, into stage: URL? = nil) throws -> [Entry] {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, size >= 0 else {
            throw Failure.invalidArchive
        }
        guard Int64(size) <= totalSizeLimit else { throw Failure.tooLarge }

        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        let signature = try source.read(upToCount: 4) ?? Data()
        if signature == Data([0x50, 0x4B, 0x05, 0x06]), (22...65_557).contains(size) {
            let record = [UInt8](try source.read(upToCount: size - 4) ?? Data())
            if record.count == size - 4, record.prefix(16).allSatisfy({ $0 == 0 }) {
                let commentSize = Int(record[16]) + Int(record[17]) * 256
                if size == 22 + commentSize { return [] }
            }
            throw Failure.invalidArchive
        }

        guard let reader = archive_read_new() else { throw Failure.invalidArchive }
        defer { archive_read_free(reader) }

        // Seekable ZIP requires a central directory and rejects incomplete uploads.
        guard archive_read_support_format_zip_seekable(reader) >= ARCHIVE_WARN else {
            throw Failure.invalidArchive
        }
        if allowTar {
            guard archive_read_support_format_tar(reader) >= ARCHIVE_WARN else { throw Failure.invalidArchive }
            // Older Erosion archives were gzip-wrapped even when written in ZIP format.
            guard archive_read_support_filter_gzip(reader) >= ARCHIVE_WARN else { throw Failure.invalidArchive }
            if signature.starts(with: [0x1F, 0x8B]) {
                guard archive_read_support_format_zip_streamable(reader) >= ARCHIVE_WARN else {
                    throw Failure.invalidArchive
                }
            }
        }
        guard url.withUnsafeFileSystemRepresentation({
            archive_read_open_filename(reader, $0, 64 * 1_024)
        }) == ARCHIVE_OK else { throw Failure.invalidArchive }

        var entries: [Entry] = []
        var index = PathIndex()
        var count = 0
        var total: Int64 = 0
        var current: OpaquePointer?
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            try Task.checkCancellation()
            let result = archive_read_next_header(reader, &current)
            if result == ARCHIVE_EOF { break }
            guard result == ARCHIVE_OK, let item = current else { throw Failure.invalidArchive }
            count += 1
            guard count <= entryLimit else { throw Failure.tooLarge }

            let kind = archive_entry_filetype(item)
            let isDirectory = kind == mode_t(AE_IFDIR)
            guard isDirectory || kind == mode_t(AE_IFREG),
                  archive_entry_hardlink(item) == nil,
                  archive_entry_symlink(item) == nil,
                  archive_entry_is_encrypted(item) == 0 else {
                throw Failure.unsupportedEntry
            }
            guard let raw = archive_entry_pathname_utf8(item) ?? archive_entry_pathname(item),
                  let name = String(validatingCString: raw) else { throw Failure.unsafePath }
            if isDirectory, name == "." || name == "./" { continue }

            let path = try checkedPath(name, directory: isDirectory)
            let size = archive_entry_size(item)
            guard !isDirectory || size == 0 else { throw Failure.unsupportedEntry }
            try index.insert(path, directory: isDirectory)
            try checkSize(size, total: &total)

            let output = stage?.appendingPathComponent(path, isDirectory: isDirectory)
            let file = try createOutput(at: output, directory: isDirectory)
            defer { try? file?.close() }

            var remaining = size
            while true {
                try Task.checkCancellation()
                let bytes = buffer.withUnsafeMutableBytes { rawBuffer in
                    archive_read_data(reader, rawBuffer.baseAddress, rawBuffer.count)
                }
                guard bytes >= 0 else { throw Failure.invalidArchive }
                if bytes == 0 { break }
                guard Int64(bytes) <= remaining else { throw Failure.invalidArchive }
                remaining -= Int64(bytes)
                if let file {
                    try file.write(contentsOf: Data(buffer.prefix(bytes)))
                }
            }
            guard remaining == 0 else { throw Failure.invalidArchive }
            try file?.synchronize()
            entries.append(Entry(path: path, size: size, isDirectory: isDirectory))
        }

        guard archive_format(reader) != 0, archive_read_close(reader) == ARCHIVE_OK else {
            throw Failure.invalidArchive
        }
        return entries
    }

    private static func createOutput(at url: URL?, directory: Bool) throws -> FileHandle? {
        guard let url else { return nil }
        let manager = FileManager.default
        if directory {
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
            return nil
        }
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw Failure.inaccessibleDestination
        }
        return try FileHandle(forWritingTo: url)
    }

    private static func pathExists(_ url: URL) -> Bool {
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &info) == 0
        }
    }

    private static func checkSize(_ size: Int64, total: inout Int64) throws {
        guard size >= 0, size <= memberSizeLimit, size <= totalSizeLimit - total else {
            throw Failure.tooLarge
        }
        total += size
    }

    private static func checkedPath(_ raw: String, directory: Bool) throws -> String {
        guard raw.utf8.count <= 1_024, !raw.hasPrefix("/"), !raw.contains("\\"),
              !raw.contains(":"), raw.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Failure.unsafePath
        }
        var path = raw
        if path.hasPrefix("./") { path.removeFirst(2) }
        if directory, path.hasSuffix("/") { path.removeLast() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 32 else { throw Failure.tooLarge }
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasSuffix(".") && !$0.hasSuffix(" ") && $0.utf8.count <= 255 }) else {
            throw Failure.unsafePath
        }
        return path
    }

    private struct PathIndex {
        private struct State {
            let original: String
            let directory: Bool
            var explicit: Bool
        }

        private var seen: [String: State] = [:]

        mutating func insert(_ path: String, directory: Bool) throws {
            let parts = path.split(separator: "/")
            for length in 1...parts.count {
                let original = parts.prefix(length).joined(separator: "/")
                let key = original.precomposedStringWithCanonicalMapping
                    .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
                let leaf = length == parts.count
                let requiresDirectory = !leaf || directory
                if var previous = seen[key] {
                    guard previous.original.utf8.elementsEqual(original.utf8),
                          previous.directory == requiresDirectory, !leaf || !previous.explicit else {
                        throw Failure.duplicatePath
                    }
                    previous.explicit = previous.explicit || leaf
                    seen[key] = previous
                } else {
                    guard seen.count < 16_384 else { throw Failure.tooLarge }
                    seen[key] = State(original: original, directory: requiresDirectory, explicit: leaf)
                }
            }
        }
    }
}
