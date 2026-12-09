import CoreFoundation
import CryptoKit
import Foundation
import ImageIO

nonisolated enum ChromatikTool: String, CaseIterable, Identifiable, Sendable {
    case json
    case propertyList
    case base64
    case url
    case uuid
    case checksum
    case archive
    case image
    case color
    case regex
    case logs

    var id: Self { self }

    var name: String {
        switch self {
        case .json: "JSON Formatter"
        case .propertyList: "Property List Converter"
        case .base64: "Base64"
        case .url: "URL Encoding"
        case .uuid: "UUID Generator"
        case .checksum: "SHA-256 Checksum"
        case .archive: "ZIP Inspector"
        case .image: "Image Metadata"
        case .color: "Color Picker"
        case .regex: "Regular Expression Tester"
        case .logs: "Diagnostics"
        }
    }

    var icon: String {
        switch self {
        case .json: "curlybraces"
        case .propertyList: "list.bullet.rectangle"
        case .base64: "number"
        case .url: "link"
        case .uuid: "fingerprint"
        case .checksum: "checkmark.shield"
        case .archive: "archivebox"
        case .image: "photo"
        case .color: "eyedropper"
        case .regex: "asterisk"
        case .logs: "terminal"
        }
    }
}

nonisolated enum ChromatikToolOperations {
    enum Failure: LocalizedError {
        case invalidBase64
        case invalidURL
        case invalidImage
        case invalidFile
        case inputLimit
        case regexTimeout
        case unsupportedTool

        var errorDescription: String? {
            switch self {
            case .invalidBase64: "The text contains invalid Base64 data."
            case .invalidURL: "The text contains invalid percent encoding."
            case .invalidImage: "The file could not be read as an image."
            case .invalidFile: "Choose a readable regular file."
            case .inputLimit: "The input exceeds the supported limit for this tool."
            case .regexTimeout: "The expression exceeded its time limit. Try a shorter input or simpler pattern."
            case .unsupportedTool: "This operation is unavailable."
            }
        }
    }

    struct FileResult: Sendable {
        var text: String?
        var entries: [ChromatikZIP.Entry]?
        var binary: Data?
    }

    struct TextResult: Sendable {
        let text: String
        var decodedBytes: Data?
    }

    static func transform(tool: ChromatikTool, text: String, pattern: String, reverse: Bool) throws -> TextResult {
        guard text.utf8.count <= 1_024 * 1_024 else { throw Failure.inputLimit }
        switch tool {
        case .json:
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
            if reverse { return TextResult(text: "Valid JSON") }
            try checkFormattingDepth(object)
            let formatted = try JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]
            )
            return TextResult(text: String(decoding: formatted, as: UTF8.self))
        case .base64:
            if !reverse { return TextResult(text: Data(text.utf8).base64EncodedString()) }
            let input = text.filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: input) else { throw Failure.invalidBase64 }
            if let decoded = String(data: data, encoding: .utf8) {
                return TextResult(text: decoded, decodedBytes: data)
            }
            let hex = data.prefix(4_096).map { String(format: "%02X", $0) }.joined(separator: " ")
            let preview = data.count > 4_096 ? "First 4,096 bytes\n\(hex)" : hex
            return TextResult(text: "Binary data · \(data.count.formatted()) bytes\n\(preview)", decodedBytes: data)
        case .url:
            if reverse {
                guard let decoded = text.removingPercentEncoding else { throw Failure.invalidURL }
                return TextResult(text: decoded)
            }
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            guard let encoded = text.addingPercentEncoding(withAllowedCharacters: unreserved) else {
                throw Failure.invalidURL
            }
            return TextResult(text: encoded)
        case .regex:
            return TextResult(text: try matches(in: text, pattern: pattern, caseInsensitive: reverse))
        default:
            throw Failure.unsupportedTool
        }
    }

    static func inspectFile(_ file: URL, tool: ChromatikTool, binaryPlist: Bool) throws -> FileResult {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let metadata = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard metadata.isRegularFile == true else { throw Failure.invalidFile }

        switch tool {
        case .checksum:
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var sha = SHA256()
            while let buffer = try handle.read(upToCount: 1_048_576), !buffer.isEmpty {
                try Task.checkCancellation()
                sha.update(data: buffer)
            }
            return FileResult(text: sha.finalize().map { String(format: "%02x", $0) }.joined())
        case .archive:
            return FileResult(entries: try ChromatikZIP.inspect(file))
        case .image:
            return FileResult(text: try imageMetadata(at: file))
        case .propertyList:
            let limit = 16 * 1_024 * 1_024
            guard metadata.fileSize.map({ $0 <= limit }) == true else { throw Failure.inputLimit }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else { throw Failure.inputLimit }
            let value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            let format: PropertyListSerialization.PropertyListFormat = binaryPlist ? .binary : .xml
            let result = try PropertyListSerialization.data(fromPropertyList: value, format: format, options: 0)
            let text = binaryPlist ? "Binary property list · \(result.count.formatted()) bytes" : String(decoding: result, as: UTF8.self)
            return FileResult(text: text, binary: result)
        default:
            throw Failure.unsupportedTool
        }
    }

    private static func checkFormattingDepth(_ value: Any, depth: Int = 0) throws {
        guard depth < 64 else { throw Failure.inputLimit }
        if let children = value as? [Any] {
            for child in children { try checkFormattingDepth(child, depth: depth + 1) }
        } else if let children = value as? [String: Any] {
            for child in children.values { try checkFormattingDepth(child, depth: depth + 1) }
        }
    }

    private static func matches(in text: String, pattern: String, caseInsensitive: Bool) throws -> String {
        guard text.utf8.count <= 64 * 1_024, pattern.utf8.count <= 1_024 else {
            throw Failure.inputLimit
        }
        let regex = try NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
        let source = text as NSString
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(600))
        var rows: [String] = []
        var timedOut = false
        var matchLimit = false
        regex.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(location: 0, length: source.length)) {
            result, _, stop in
            if clock.now >= deadline || Task.isCancelled {
                timedOut = true
                stop.pointee = true
                return
            }
            guard let result else { return }
            guard rows.count < 100 else {
                matchLimit = true
                stop.pointee = true
                return
            }
            let contents = source.substring(with: result.range)
            let preview = contents.isEmpty ? "(empty match)" : String(contents.prefix(512))
            rows.append("UTF-16 offset \(result.range.location) · \(preview)")
        }
        try Task.checkCancellation()
        if timedOut { throw Failure.regexTimeout }
        let header = matchLimit ? "First 100 matches" : "\(rows.count.formatted()) matches"
        return ([header] + rows).joined(separator: "\n")
    }

    private static func imageMetadata(at file: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw Failure.invalidImage
        }

        var rows: [String] = []
        if let kind = CGImageSourceGetType(source) { rows.append("Type: \(kind)") }
        rows.append("Images: \(CGImageSourceGetCount(source))")
        let fields: [(CFString, String)] = [
            (kCGImagePropertyPixelWidth, "Width"),
            (kCGImagePropertyPixelHeight, "Height"),
            (kCGImagePropertyDepth, "Channel depth"),
            (kCGImagePropertyColorModel, "Color model"),
            (kCGImagePropertyProfileName, "Color profile"),
            (kCGImagePropertyOrientation, "Orientation"),
            (kCGImagePropertyHasAlpha, "Alpha channel")
        ]
        for (key, title) in fields {
            if let value = properties[key as String] { rows.append("\(title): \(value)") }
        }
        if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            let exifFields: [(CFString, String)] = [
                (kCGImagePropertyExifExposureTime, "Exposure time"),
                (kCGImagePropertyExifFNumber, "F-number"),
                (kCGImagePropertyExifISOSpeedRatings, "ISO speed"),
                (kCGImagePropertyExifFocalLength, "Focal length")
            ]
            for (key, title) in exifFields {
                if let value = exif[key as String] { rows.append("\(title): \(value)") }
            }
        }
        return rows.joined(separator: "\n")
    }
}
