import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct InspectorFileInfo: Hashable, Sendable {
    let kind: InspectorKind
    let byteCount: Int?
    let modified: Date?
    let created: Date?
    let dimensions: String?
    let type: String?
    let sensitive: Bool
}

nonisolated struct InspectorSearchResult: Sendable {
    struct Match: Identifiable, Sendable {
        let id: Int
        let excerpt: String
    }

    var matches: [Match] = []
    var skippedLines = 0
    var reachedLimit = false
}

nonisolated struct InspectorComparison: Sendable {
    struct TextChange: Identifiable, Sendable {
        let id: Int
        let removed: String?
        let inserted: String?
    }

    let equal: Bool
    let firstDifference: Int?
    let leftDigest: String
    let rightDigest: String
    let changes: [TextChange]
}

nonisolated enum InspectorFileError: LocalizedError {
    case outsideFolder
    case invalidFile
    case sensitiveFile
    case unsupportedSearchEncoding

    var errorDescription: String? {
        switch self {
        case .outsideFolder: return "The file is outside the selected folder."
        case .invalidFile: return "Choose a regular file. Symbolic links cannot be inspected."
        case .sensitiveFile: return "This file is recognized as a credential container. Only metadata is available."
        case .unsupportedSearchEncoding: return "Whole-file search requires UTF-8. You can search the loaded text preview."
        }
    }
}

nonisolated enum InspectorFiles {
    static func perform<T: Sendable>(_ work: @Sendable @escaping () throws -> T) async throws -> T {
        let worker = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func read<T>(
        _ url: URL, scope: URL?, body: (URL, URLResourceValues) throws -> T
    ) throws -> T {
        let grant = scope ?? url
        let accessible = grant.startAccessingSecurityScopedResource()
        defer { if accessible { grant.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL else { throw InspectorFileError.invalidFile }
        if let scope {
            let root = scope.resolvingSymlinksInPath().standardizedFileURL.path
            let candidate = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard candidate.hasPrefix(root.hasSuffix("/") ? root : root + "/") else {
                throw InspectorFileError.outsideFolder
            }
        }
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
            .creationDateKey, .contentTypeKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw InspectorFileError.invalidFile
        }
        return try body(url, values)
    }

    static func info(_ url: URL, scope: URL?) throws -> InspectorFileInfo {
        try read(url, scope: scope) { url, values in
            let bytes = try prefix(url, count: 4_096)
            let sensitive = InspectorPrivacy.sensitiveFilename(url.lastPathComponent) ||
                String(decoding: bytes, as: UTF8.self).range(
                    of: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"#, options: [.regularExpression, .caseInsensitive]
                ) != nil
            let imageType = values.contentType?.conforms(to: .image) == true ||
                UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
            let kind = InspectorKind.identify(extension: url.pathExtension, bytes: bytes, image: imageType)
            var dimensions: String?
            if kind == .image, !sensitive,
               let image = CGImageSourceCreateWithURL(url as CFURL, nil),
               let metadata = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
               let width = metadata[kCGImagePropertyPixelWidth] as? Int,
               let height = metadata[kCGImagePropertyPixelHeight] as? Int {
                dimensions = "\(width) × \(height)"
            }
            return InspectorFileInfo(
                kind: kind, byteCount: values.fileSize, modified: values.contentModificationDate,
                created: values.creationDate, dimensions: dimensions, type: values.contentType?.identifier,
                sensitive: sensitive
            )
        }
    }

    static func parse(_ url: URL, scope: URL?, kind: InspectorKind) throws -> InspectorParsed {
        try read(url, scope: scope) { url, _ in
            let bytes = try prefix(url, count: InspectorParser.previewLimit + 1)
            return InspectorParser.parse(
                bytes.prefix(InspectorParser.previewLimit), kind: kind, truncated: bytes.count > InspectorParser.previewLimit
            )
        }
    }

    static func image(_ url: URL, scope: URL?) throws -> Data {
        try read(url, scope: scope) { url, _ in
            let options: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_600
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
                  width <= 50_000_000 / height,
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output as CFMutableData, UTType.png.identifier as CFString, 1, nil
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, thumbnail, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return output as Data
        }
    }

    static func hex(_ url: URL, scope: URL?, offset: Int, count: Int) throws -> String {
        try read(url, scope: scope) { url, _ in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            return InspectorParser.hex(try handle.read(upToCount: count) ?? Data(), offset: offset)
        }
    }

    static func search(_ query: String, url: URL, scope: URL?) throws -> InspectorSearchResult {
        try read(url, scope: scope) { url, _ in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let prefix = try handle.read(upToCount: 3) ?? Data()
            guard !prefix.starts(with: [0xff, 0xfe]), !prefix.starts(with: [0xfe, 0xff]) else {
                throw InspectorFileError.unsupportedSearchEncoding
            }
            try handle.seek(toOffset: prefix.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0)
            var result = InspectorSearchResult()
            var pending = Data()
            var skipLine = false
            var privateKey = false
            var lineNumber = 0

            func finishLine() {
                lineNumber += 1
                defer {
                    pending.removeAll(keepingCapacity: true)
                    skipLine = false
                }
                let line = String(decoding: pending, as: UTF8.self)
                if let marker = line.range(of: "-----BEGIN", options: .caseInsensitive),
                   line[marker.lowerBound...].localizedCaseInsensitiveContains("PRIVATE KEY-----") {
                    privateKey = true
                }
                if privateKey {
                    if let marker = line.range(of: "-----END", options: .caseInsensitive),
                       line[marker.lowerBound...].localizedCaseInsensitiveContains("PRIVATE KEY-----") {
                        privateKey = false
                    }
                    return
                }
                if skipLine {
                    result.skippedLines += 1
                    return
                }
                if let match = searchedExcerpt(line, query: query) {
                    result.matches.append(InspectorSearchResult.Match(id: lineNumber, excerpt: match))
                }
            }

            while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
                try Task.checkCancellation()
                var start = chunk.startIndex
                while start < chunk.endIndex {
                    let end = chunk[start...].firstIndex(of: 10) ?? chunk.endIndex
                    if !skipLine, pending.count + (end - start) <= 1_048_576 {
                        pending.append(contentsOf: chunk[start..<end])
                    } else {
                        skipLine = true
                    }
                    if end == chunk.endIndex { break }
                    finishLine()
                    if result.matches.count == 100 {
                        result.reachedLimit = true
                        return result
                    }
                    start = end + 1
                }
            }
            if !pending.isEmpty || skipLine { finishLine() }
            return result
        }
    }

    static func searchedExcerpt(_ raw: String, query: String) -> String? {
        guard raw.localizedCaseInsensitiveContains(query) else { return nil }
        let line = InspectorPrivacy.redact(raw)
        guard let range = line.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let index = line.index(range.lowerBound, offsetBy: -120, limitedBy: line.startIndex) ?? line.startIndex
        let preview = line[index...].prefix(512)
        return (index == line.startIndex ? "" : "…") + String(preview) +
            (preview.endIndex == line.endIndex ? "" : "…")
    }

    static func compare(
        _ first: URL, scope: URL?, firstKind: InspectorKind, with second: URL, secondKind: InspectorKind
    ) throws -> InspectorComparison {
        try read(first, scope: scope) { first, _ in
            try read(second, scope: nil) { second, _ in
                let left = try FileHandle(forReadingFrom: first)
                defer { try? left.close() }
                let right = try FileHandle(forReadingFrom: second)
                defer { try? right.close() }
                var leftHash = SHA256()
                var rightHash = SHA256()
                var offset = 0
                var firstDifference: Int?

                while true {
                    try Task.checkCancellation()
                    let a = try readChunk(left, size: 65_536)
                    let b = try readChunk(right, size: 65_536)
                    if a.isEmpty && b.isEmpty { break }
                    leftHash.update(data: a)
                    rightHash.update(data: b)
                    if firstDifference == nil, a != b {
                        let localOffset = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset
                        firstDifference = offset + (localOffset ?? min(a.count, b.count))
                    }
                    offset += a.count
                }
                let changes: [InspectorComparison.TextChange]
                if firstDifference != nil, firstKind.textual, secondKind.textual,
                   let leftPreview = try comparisonText(first, kind: firstKind),
                   let rightPreview = try comparisonText(second, kind: secondKind) {
                    changes = compareText(leftPreview, rightPreview)
                } else {
                    changes = []
                }
                return InspectorComparison(
                    equal: firstDifference == nil, firstDifference: firstDifference,
                    leftDigest: leftHash.finalize().map { String(format: "%02x", $0) }.joined(),
                    rightDigest: rightHash.finalize().map { String(format: "%02x", $0) }.joined(),
                    changes: changes
                )
            }
        }
    }

    private static func prefix(_ url: URL, count: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try readChunk(handle, size: count)
    }

    private static func readChunk(_ handle: FileHandle, size: Int) throws -> Data {
        var chunk = try handle.read(upToCount: size) ?? Data()
        while !chunk.isEmpty, chunk.count < size,
              let next = try handle.read(upToCount: size - chunk.count), !next.isEmpty {
            chunk.append(next)
        }
        return chunk
    }

    private static func comparisonText(_ url: URL, kind: InspectorKind) throws -> [String]? {
        let data = try prefix(url, count: InspectorParser.previewLimit + 1)
        let parsed = InspectorParser.parse(
            data.prefix(InspectorParser.previewLimit), kind: kind, truncated: data.count > InspectorParser.previewLimit
        )
        guard let text = parsed.formatted ?? parsed.raw else { return nil }
        return text.split(maxSplits: 500, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .prefix(500).map { String($0.prefix(1_024)) }
    }

    private static func compareText(_ first: [String], _ second: [String]) -> [InspectorComparison.TextChange] {
        let delta = second.difference(from: first)
        let changes = delta.removals.reversed() + delta.insertions
        return changes.prefix(100).enumerated().map { index, change in
            switch change {
            case let .remove(offset, element, _):
                InspectorComparison.TextChange(id: index, removed: "\(offset + 1)  \(element)", inserted: nil)
            case let .insert(offset, element, _):
                InspectorComparison.TextChange(id: index, removed: nil, inserted: "\(offset + 1)  \(element)")
            }
        }
    }
}
