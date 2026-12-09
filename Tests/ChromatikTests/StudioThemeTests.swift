import Foundation
import XCTest
@testable import ChromatikCore

final class StudioThemeTests: XCTestCase {
    func testDialerExportContainsEveryKeyAndAppearance() throws {
        let allPaths = StudioDialerKey.allCases.flatMap { key in
            StudioDialerFormat.Variant.allCases.map { StudioDialerFormat.filePath(for: key, variant: $0) }
        }
        XCTAssertEqual(Set(allPaths).count, 72)
        XCTAssertTrue(allPaths.contains("TelephonyUI-10/other-1---white.png"))
        XCTAssertTrue(allPaths.contains("TelephonyUI-10/other-2-A B C-hi-white.png"))
        XCTAssertTrue(allPaths.contains("TelephonyUI-10/other-0-+--mask-bold.png"))
        XCTAssertTrue(allPaths.contains("TelephonyUI-10/other-*---mask.png"))
        let parsed = try StudioDialerFormat.assets(in: allPaths.reversed())
        XCTAssertEqual(Set(parsed.keys), Set(StudioDialerKey.allCases))
        for key in StudioDialerKey.allCases {
            XCTAssertEqual(parsed[key]?.count, 6)
            XCTAssertEqual(parsed[key]?.first, StudioDialerFormat.filePath(for: key, variant: .mask))
        }
    }

    func testDialerRecognizesLegacyWrapperAndIgnoresMetadata() throws {
        let path = "Archive/TelephonyUI-8/us-7-P Q R S--white.png"
        let parsed = try StudioDialerFormat.assets(in: [path, "__MACOSX/Archive/._example", "README.txt"])
        XCTAssertEqual(parsed, [.seven: [path]])
    }

    func testDialerRejectsUnsupportedAndConflictingPayload() throws {
        XCTAssertThrowsError(try StudioDialerFormat.assets(in: [
            "TelephonyUI-10/anything-1.png", "TelephonyUI-10/other-2-A B C--mask.jpg", "TelephonyUI-10/other-3-W X Y Z--white.png"
        ])) { XCTAssertEqual($0 as? StudioFormatError, .noDialerAssets) }
        XCTAssertThrowsError(try StudioDialerFormat.assets(in: [
            "TelephonyUI-10/us-1---mask.png", "TelephonyUI-10/eu-1---mask.png"
        ])) { XCTAssertEqual($0 as? StudioFormatError, .conflictingDialerAssets) }
        XCTAssertThrowsError(try StudioDialerFormat.assets(in: [
            "TelephonyUI-8/us-1---mask.png", "TelephonyUI-10/us-2-A B C--mask.png"
        ])) { XCTAssertEqual($0 as? StudioFormatError, .conflictingDialerAssets) }
    }

    func testWallpaperValidationPrefersThumbnailsAndCountsDistinctDescriptors() throws {
        let root = "Wrapped/ordered-descriptors"
        let layout = try StudioWallpaperLayout.validate([
            .init(path: "\(root)/A/Wallpaper.plist", isDirectory: false),
            .init(path: "\(root)/A/Asset.png", isDirectory: false),
            .init(path: "\(root)/A/Snapshot.jpg", isDirectory: false),
            .init(path: "\(root)/B/Preview.heic", isDirectory: false),
            .init(path: "\(root)/B/Wallpaper.plist", isDirectory: false),
            .init(path: "\(root)/Ignored/Unused.png", isDirectory: true),
            .init(path: "__MACOSX/\(root)/C/Wallpaper.plist", isDirectory: false)
        ])
        XCTAssertEqual(layout.provider, .collections)
        XCTAssertEqual(layout.descriptorPaths, ["\(root)/A", "\(root)/B"])
        XCTAssertEqual(layout.previews, ["\(root)/A/Snapshot.jpg", "\(root)/B/Preview.heic", "\(root)/A/Asset.png"])
        XCTAssertEqual(layout.propertyLists, ["\(root)/A/Wallpaper.plist", "\(root)/B/Wallpaper.plist"])
    }

    func testWallpaperRequiresValidDictionaryMetadata() throws {
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let data = try PropertyListSerialization.data(fromPropertyList: ["identifier": 42], format: format, options: 0)
            XCTAssertNoThrow(try StudioWallpaperLayout.validatePropertyList(data))
        }
        let array = try PropertyListSerialization.data(fromPropertyList: ["identifier"], format: .xml, options: 0)
        XCTAssertThrowsError(try StudioWallpaperLayout.validatePropertyList(array))
        XCTAssertThrowsError(try StudioWallpaperLayout.validatePropertyList(Data("broken".utf8)))
    }

    func testWallpaperProvidersAndAmbiguity() throws {
        let mercury = "Container/Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.MercuryPoster/descriptors/bundle/Wallpaper.plist"
        let video = "video-descriptor/asset/VideoCAML/background.mov"
        XCTAssertEqual(try StudioWallpaperLayout.validate([.init(path: mercury, isDirectory: false)]).provider, .mercury)
        XCTAssertEqual(try StudioWallpaperLayout.validate([.init(path: video, isDirectory: false)]).provider, .photos)
        XCTAssertThrowsError(try StudioWallpaperLayout.validate([
            .init(path: "Unsupported/com.apple.MercuryPoster/descriptors/bundle/Wallpaper.plist", isDirectory: false)
        ]))
        XCTAssertThrowsError(try StudioWallpaperLayout.validate([
            .init(path: "descriptor/bundle/README", isDirectory: false), .init(path: "other/Preview.jpg", isDirectory: false),
        ])) { XCTAssertEqual($0 as? StudioFormatError, .noWallpaperDescriptors) }
        XCTAssertThrowsError(try StudioWallpaperLayout.validate([
            .init(path: mercury, isDirectory: false), .init(path: video, isDirectory: false),
        ])) { XCTAssertEqual($0 as? StudioFormatError, .ambiguousWallpaperDescriptors) }
    }
}
