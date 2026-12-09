import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct StudioRGB: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    var cgColor: CGColor { CGColor(red: red, green: green, blue: blue, alpha: 1) }

    static let ink = Self(red: 0.12, green: 0.15, blue: 0.19)
    static let paper = Self(red: 0.93, green: 0.95, blue: 0.98)
}

nonisolated struct StudioDialerDraft: Codable, Equatable, Identifiable, Sendable {
    enum Typeface: String, Codable, CaseIterable, Identifiable {
        case sans = "Sans", serif = "Serif", mono = "Mono"

        var id: Self { self }
        var postScriptName: String {
            switch self {
            case .sans: "HelveticaNeue-Bold"
            case .serif: "Georgia-Bold"
            case .mono: "Menlo-Bold"
            }
        }
    }

    struct Asset: Codable, Equatable, Sendable {
        var image: Data
        var showLabel: Bool = true
        var zoom: Double = 1
        var horizontal: Double = 0
        var vertical: Double = 0
    }

    var id = UUID()
    var name = "Untitled Dialer"
    var keys: [StudioDialerKey: Asset] = [:]
    var background: Asset?
    var backgroundColor: StudioRGB = .ink
    var keyColor: StudioRGB = .paper
    var letteringColor: StudioRGB = .ink
    var typeface: Typeface = .sans
    var typeScale: Double = 1
    var keySize: Int = 205
    var circleKeys = true

    mutating func randomize() {
        let palettes: [(StudioRGB, StudioRGB, StudioRGB)] = [
            (.init(red: 0.12, green: 0.15, blue: 0.20), .init(red: 0.65, green: 0.89, blue: 0.97), .ink),
            (.init(red: 0.21, green: 0.12, blue: 0.28), .init(red: 0.88, green: 0.72, blue: 0.93), .ink),
            (.init(red: 0.91, green: 0.86, blue: 0.73), .init(red: 0.19, green: 0.28, blue: 0.25), .paper),
            (.init(red: 0.24, green: 0.12, blue: 0.12), .init(red: 0.98, green: 0.79, blue: 0.63), .ink)
        ]
        if let palette = palettes.filter({ $0.1 != keyColor }).randomElement() {
            (backgroundColor, keyColor, letteringColor) = palette
        }
        typeface = Typeface.allCases.randomElement() ?? typeface
        typeScale = Double.random(in: 0.82...1.25)
        keySize = Int.random(in: 150...225)
        circleKeys.toggle()
    }
}

nonisolated enum StudioImages {
    static func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw StudioFormatError.noUsableImage }
        guard size <= limit else { throw StudioFormatError.fileTooLarge(limit / (1024 * 1024)) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw StudioFormatError.fileTooLarge(limit / (1024 * 1024)) }
        return data
    }

    static func image(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source, maxPixels: maxPixels)
    }

    static func preview(at url: URL, maxPixels: Int) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return thumbnail(source, maxPixels: maxPixels)
    }

    static func isPNG(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier else { return false }
        return thumbnail(source, maxPixels: 128) != nil
    }

    static func encode(_ image: CGImage, type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            throw StudioFormatError.noUsableImage
        }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        CGImageDestinationAddImage(writer, image, options)
        guard CGImageDestinationFinalize(writer) else { throw StudioFormatError.noUsableImage }
        return data as Data
    }

    static func normalized(_ url: URL) throws -> Data {
        let data = try read(url, limit: 32 * 1024 * 1024)
        guard let image = image(data, maxPixels: 640) else { throw StudioFormatError.noUsableImage }
        return try encode(image, type: .png)
    }

    private static func thumbnail(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...20_000).contains(width), (1...20_000).contains(height), width * height <= 80_000_000 else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}

nonisolated enum StudioDialerRenderer {
    static func png(for key: StudioDialerKey, draft: StudioDialerDraft, size: Int) throws -> Data {
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let width = bounds.width
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioFormatError.noUsableImage
        }
        let mask = draft.circleKeys ? CGPath(ellipseIn: bounds, transform: nil) :
            CGPath(roundedRect: bounds, cornerWidth: width * 0.12, cornerHeight: width * 0.12, transform: nil)
        context.addPath(mask)
        context.clip()
        let assignment = draft.keys[key]
        if assignment?.showLabel != false {
            context.setFillColor(draft.keyColor.cgColor)
            context.fill(bounds)
        }
        if let asset = assignment ?? draft.background, let image = StudioImages.image(asset.image, maxPixels: 640) {
            let rect = placed(size: CGSize(width: image.width, height: image.height), in: bounds.size, asset: asset)
            context.draw(image, in: rect.offsetBy(dx: 0, dy: bounds.height - 2 * rect.midY))
            if assignment?.showLabel != false {
                let shade = draft.letteringColor.red + draft.letteringColor.green + draft.letteringColor.blue > 1.5 ? 0.0 : 1.0
                context.setFillColor(CGColor(gray: shade, alpha: 0.45))
                context.fill(bounds)
            }
        }
        if assignment?.showLabel != false {
            let hasLettering = !key.lettering.isEmpty
            draw(key.displaySymbol, middle: width * (hasLettering ? 0.57 : 0.5), size: width * 0.39 * draft.typeScale,
                 draft: draft, context: context, width: width)
            if hasLettering {
                draw(key.lettering, middle: width * 0.29, size: width * 0.12 * draft.typeScale,
                     draft: draft, context: context, width: width)
            }
        }
        guard let image = context.makeImage() else { throw StudioFormatError.noUsableImage }
        return try StudioImages.encode(image, type: .png)
    }

    static func placed(size: CGSize, in bounds: CGSize, asset: StudioDialerDraft.Asset) -> CGRect {
        let scale = max(bounds.width / size.width, bounds.height / size.height) * asset.zoom
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: (bounds.width - width) * (1 + asset.horizontal) / 2,
                      y: (bounds.height - height) * (1 + asset.vertical) / 2,
                      width: width, height: height)
    }

    private static func draw(_ value: String, middle: CGFloat, size: CGFloat, draft: StudioDialerDraft,
                             context: CGContext, width: CGFloat) {
        let font = CTFontCreateWithName(draft.typeface.postScriptName as CFString, size, nil)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: draft.letteringColor.cgColor] as CFDictionary
        guard let string = CFAttributedStringCreate(nil, value as CFString, attributes) else { return }
        let line = CTLineCreateWithAttributedString(string)
        let lineBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: width / 2 - lineBounds.midX, y: middle - lineBounds.midY)
        CTLineDraw(line, context)
    }
}
