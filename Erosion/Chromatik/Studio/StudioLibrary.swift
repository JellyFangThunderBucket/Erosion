import CoreGraphics
import Foundation
import UniformTypeIdentifiers

nonisolated struct StudioWallpaperManifest: Codable, Sendable {
    let provider: StudioWallpaperLayout.Provider
    let descriptors: Int
}

nonisolated enum StudioLibrary {
    static let packageLimit = 128 * 1024 * 1024

    static func dialer(from url: URL) throws -> StudioDialerDraft {
        try securityScoped(url) {
            let listed = try ChromatikZIP.inspect(url)
            let matches = try StudioDialerFormat.assets(in: listed.filter { !$0.isDirectory }.map(\.path))
            let matchedPaths = Set(matches.values.flatMap { $0 })
            for entry in listed where matchedPaths.contains(entry.path) && entry.size > 8 * 1024 * 1024 {
                throw StudioFormatError.invalidDialerAsset(entry.path)
            }
            return try withTemporaryDirectory { temporary in
                try ChromatikZIP.extract(url, to: temporary.appendingPathComponent("extracted", isDirectory: true))
                let extracted = temporary.appendingPathComponent("extracted", isDirectory: true)
                var draft = StudioDialerDraft()
                draft.name = collectionName(url.deletingPathExtension().lastPathComponent)
                draft.circleKeys = false
                for (key, paths) in matches {
                    for (index, path) in paths.enumerated() {
                        try Task.checkCancellation()
                        let target = extracted.appendingPathComponent(path)
                        let input = try StudioImages.read(target, limit: 8 * 1024 * 1024)
                        guard StudioImages.isPNG(input) else { throw StudioFormatError.invalidDialerAsset(path) }
                        if index == 0, let image = StudioImages.image(input, maxPixels: 640) {
                            draft.keys[key] = .init(image: try StudioImages.encode(image, type: .png), showLabel: false)
                        }
                    }
                }
                return draft
            }
        }
    }

    static func dialerArchive(_ draft: StudioDialerDraft) throws -> Data {
        try withTemporaryDirectory { temporary in
            var files: [String: Data] = [:]
            for key in StudioDialerKey.allCases {
                try Task.checkCancellation()
                let image = try StudioDialerRenderer.png(for: key, draft: draft, size: draft.keySize)
                for variant in StudioDialerFormat.Variant.allCases {
                    files[StudioDialerFormat.filePath(for: key, variant: variant)] = image
                }
            }
            let target = temporary.appendingPathComponent("Dialer.zip")
            try ChromatikZIP.write(files, to: target)
            return try StudioImages.read(target, limit: packageLimit)
        }
    }

    static func artwork(from urls: [URL]) throws -> [Data] {
        try urls.map { url in
            try securityScoped(url) { try StudioImages.normalized(url) }
        }
    }

    static func wallpaper(from url: URL) throws -> (data: Data, name: String, metadata: Data, preview: Data?) {
        try securityScoped(url) {
            let input = try StudioImages.read(url, limit: packageLimit)
            return try withTemporaryDirectory { temporary in
                let local = temporary.appendingPathComponent("Wallpaper.tendies")
                try input.write(to: local, options: .atomic)
                let layout = try wallpaperLayout(local)
                let extracted = temporary.appendingPathComponent("extracted", isDirectory: true)
                try ChromatikZIP.extract(local, to: extracted, allowTar: true)
                for path in layout.propertyLists {
                    let data = try StudioImages.read(extracted.appendingPathComponent(path), limit: 4 * 1024 * 1024)
                    try StudioWallpaperLayout.validatePropertyList(data)
                }
                let thumb = try layout.previews.lazy.prefix(16).compactMap { path -> CGImage? in
                    StudioImages.preview(at: extracted.appendingPathComponent(path), maxPixels: 192)
                }.first.map { try StudioImages.encode($0, type: .jpeg) }
                let metadata = try JSONEncoder().encode(StudioWallpaperManifest(provider: layout.provider,
                                                                                 descriptors: layout.descriptorPaths.count))
                return (input, collectionName(url.deletingPathExtension().lastPathComponent), metadata, thumb)
            }
        }
    }

    static func wallpaperGallery(_ data: Data) throws -> [Data] {
        try withTemporaryDirectory { temporary in
            let local = temporary.appendingPathComponent("Wallpaper.tendies")
            try data.write(to: local, options: .atomic)
            let layout = try wallpaperLayout(local)
            let extracted = temporary.appendingPathComponent("extracted", isDirectory: true)
            try ChromatikZIP.extract(local, to: extracted, allowTar: true)
            return try layout.previews.prefix(16).compactMap { path in
                try Task.checkCancellation()
                guard let image = StudioImages.preview(at: extracted.appendingPathComponent(path), maxPixels: 1_600) else { return nil }
                return try StudioImages.encode(image, type: .jpeg)
            }
        }
    }

    static func collectionName(_ proposed: String) -> String {
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = trimmed.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String.UnicodeScalarView(allowed)).prefix(80)
        return name.isEmpty ? "Untitled Collection" : String(name)
    }

    static func exportName(_ name: String) -> String {
        let sections = collectionName(name).components(separatedBy: CharacterSet(charactersIn: "/\\:"))
        return sections.joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    private static func wallpaperLayout(_ url: URL) throws -> StudioWallpaperLayout {
        let entries = try ChromatikZIP.inspect(url, allowTar: true)
        return try StudioWallpaperLayout.validate(entries.map { .init(path: $0.path, isDirectory: $0.isDirectory) })
    }

    private static func withTemporaryDirectory<T>(_ action: (URL) throws -> T) throws -> T {
        let manager = FileManager.default
        let url = manager.temporaryDirectory.appendingPathComponent("Studio-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: url, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: url) }
        return try action(url)
    }

    private static func securityScoped<T>(_ url: URL, _ action: () throws -> T) throws -> T {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try action()
    }
}
