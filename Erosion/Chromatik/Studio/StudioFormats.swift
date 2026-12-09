import Foundation

nonisolated enum StudioFormatError: LocalizedError, Equatable {
    case noDialerAssets
    case conflictingDialerAssets
    case invalidDialerAsset(String)
    case noWallpaperDescriptors
    case ambiguousWallpaperDescriptors
    case invalidWallpaperMetadata
    case noUsableImage
    case fileTooLarge(Int)
    case missingCollection

    var errorDescription: String? {
        switch self {
        case .noDialerAssets: "The archive has no recognizable TelephonyUI keypad PNGs."
        case .conflictingDialerAssets: "The archive contains competing assets for the same key or several keypad folders."
        case .invalidDialerAsset(let path): "The keypad asset “\(path)” is not a supported PNG."
        case .noWallpaperDescriptors: "The package has no supported PosterBoard descriptor collection."
        case .ambiguousWallpaperDescriptors: "The package has more than one matching PosterBoard descriptor collection."
        case .invalidWallpaperMetadata: "A PosterBoard descriptor property list could not be read as a dictionary."
        case .noUsableImage: "The selected image could not be decoded."
        case .fileTooLarge(let limit): "This item exceeds the \(limit) MB Studio limit."
        case .missingCollection: "This collection is no longer available."
        }
    }
}

nonisolated enum StudioDialerKey: String, Codable, CaseIterable, CodingKeyRepresentable, Identifiable {
    case one = "1", two = "2", three = "3", four = "4", five = "5", six = "6"
    case seven = "7", eight = "8", nine = "9", star = "*", zero = "0", pound = "#"

    var id: Self { self }

    var lettering: String {
        switch self {
        case .one, .star, .pound: ""
        case .two: "A B C"
        case .three: "D E F"
        case .four: "G H I"
        case .five: "J K L"
        case .six: "M N O"
        case .seven: "P Q R S"
        case .eight: "T U V"
        case .nine: "W X Y Z"
        case .zero: "+"
        }
    }

    var displaySymbol: String {
        self == .star ? "✱" : rawValue
    }

    var accessibilityName: String {
        switch self {
        case .star: "Star"
        case .pound: "Pound"
        default: rawValue
        }
    }
}

nonisolated enum StudioDialerFormat {
    enum Variant: String, CaseIterable {
        case mask = "--mask", white = "--white", highlightMask = "-hi-mask", highlightWhite = "-hi-white"
        case boldWhite = "--white-bold", boldMask = "--mask-bold"
    }

    // The letters and separators mirror KeypadID in Erosion. A package prefix is required,
    // but Erosion uses the device's region when applying imported images.
    static func filePath(for key: StudioDialerKey, variant: Variant) -> String {
        "TelephonyUI-10/other-\(key.rawValue)-\(key.lettering)\(variant.rawValue).png"
    }

    static func assets(in paths: [String]) throws -> [StudioDialerKey: [String]] {
        let supportedFolders = Set(["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"])
        var variants: [StudioDialerKey: [Variant: String]] = [:]
        var assetFolder: String?
        for path in paths {
            let components = path.split(separator: "/").map(String.init)
            guard let file = components.last, !components.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }),
                  file.lowercased().hasSuffix(".png") else { continue }
            let folder = components.dropLast()
            guard folder.count <= 1 || (folder.count == 2 && folder.last.map(supportedFolders.contains) == true) else { continue }
            guard let separator = file.firstIndex(of: "-"), separator > file.startIndex else { continue }
            let stem = file[separator..<file.index(file.endIndex, offsetBy: -4)]
            guard let key = StudioDialerKey.allCases.first(where: { stem.hasPrefix("-\($0.rawValue)-\($0.lettering)") }),
                  let variant = Variant(rawValue: String(stem.dropFirst(key.lettering.count + 3))) else { continue }
            let directory = folder.joined(separator: "/")
            guard assetFolder == nil || assetFolder == directory,
                  variants[key]?[variant] == nil else { throw StudioFormatError.conflictingDialerAssets }
            assetFolder = directory
            variants[key, default: [:]][variant] = path
        }
        guard !variants.isEmpty else { throw StudioFormatError.noDialerAssets }
        return variants.mapValues { entries in Variant.allCases.compactMap { entries[$0] } }
    }
}

nonisolated struct StudioWallpaperLayout: Equatable, Sendable {
    enum Provider: String, Codable, Sendable {
        case collections = "Collections"
        case mercury = "Mercury"
        case photos = "Photos"
    }

    struct Entry: Equatable, Sendable {
        let path: String
        let isDirectory: Bool
    }

    let provider: Provider
    let descriptorPaths: [String]
    let previews: [String]
    let propertyLists: [String]

    private static let providerContainers: [(Provider, String)] = [
        (.collections, "com.apple.WallpaperKit.CollectionsPoster"),
        (.mercury, "com.apple.MercuryPoster"),
        (.photos, "com.apple.PhotosUIPrivate.PhotosPosterProvider")
    ]

    private static let containerPrefix = ["Library", "Application Support", "PRBPosterExtensionDataStore", "61", "Extensions"]
    private static let dictionaryFiles = Set(["Wallpaper.plist", "com.apple.posterkit.provider.contents.userInfo"])
    private static let imageExtensions = Set(["jpg", "jpeg", "png", "heic", "heif", "tiff", "gif", "bmp", "webp"])
    private static let mediaExtensions = imageExtensions.union(["mov", "mp4", "m4v", "caml"])

    static func validate(_ entries: [Entry]) throws -> StudioWallpaperLayout {
        struct Candidate: Hashable {
            let root: String
            let provider: Provider
        }

        var candidates: [Candidate: Set<String>] = [:]
        var previewPaths: [Candidate: [String]] = [:]
        var propertyLists: [Candidate: [String]] = [:]
        for entry in entries where !entry.isDirectory {
            let parts = entry.path.split(separator: "/").map(String.init)
            guard let name = parts.last, !parts.contains(where: { $0 == "__MACOSX" || $0.hasPrefix(".") }),
                  let root = parts.firstIndex(where: { $0.localizedCaseInsensitiveContains("descriptor") }),
                  root + 2 < parts.count else { continue }

            let container = Array(parts.prefix(root))
            let provider: Provider
            if root <= 1 {
                provider = parts[root].localizedCaseInsensitiveContains("video-descriptor") ? .photos : .collections
            } else if parts[root] == "descriptors",
                      let matcher = providerContainers.first(where: { candidate in
                          let expected = containerPrefix + [candidate.1]
                          return (root == expected.count + 1 || root == expected.count + 2)
                              && container.suffix(expected.count).elementsEqual(expected)
                              && container[root - expected.count - 1].localizedCaseInsensitiveContains("container")
                      }) {
                provider = matcher.0
            } else {
                continue
            }

            let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
            let isPosterMetadata = name == "Wallpaper.plist" || name.hasPrefix("com.apple.posterkit.provider.")
            guard isPosterMetadata || mediaExtensions.contains(ext) else { continue }
            let candidate = Candidate(root: parts[...root].joined(separator: "/"), provider: provider)
            candidates[candidate, default: []].insert(parts[...(root + 1)].joined(separator: "/"))
            if imageExtensions.contains(ext) { previewPaths[candidate, default: []].append(entry.path) }
            if dictionaryFiles.contains(name) { propertyLists[candidate, default: []].append(entry.path) }
        }
        guard let match = candidates.first else { throw StudioFormatError.noWallpaperDescriptors }
        guard candidates.count == 1 else { throw StudioFormatError.ambiguousWallpaperDescriptors }
        let previews = previewPaths[match.key, default: []].sorted { left, right in
            func rank(_ path: String) -> Int {
                let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
                return name.contains("preview") || name.contains("snapshot") || name.contains("thumbnail") ? 0 : 1
            }
            return rank(left) == rank(right) ? left < right : rank(left) < rank(right)
        }
        let provider: Provider = match.key.provider == .collections && entries.contains {
            $0.path.hasPrefix(match.key.root + "/") && $0.path.split(separator: "/").contains("VideoCAML")
        } ? .photos : match.key.provider
        return .init(provider: provider, descriptorPaths: match.value.sorted(), previews: previews,
                     propertyLists: propertyLists[match.key, default: []].sorted())
    }

    static func validatePropertyList(_ data: Data) throws {
        let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard plist is [String: Any] else { throw StudioFormatError.invalidWallpaperMetadata }
    }
}
