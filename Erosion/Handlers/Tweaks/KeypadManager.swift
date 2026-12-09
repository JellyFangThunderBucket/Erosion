//
//  KeypadManager.swift
//  Erosion
//
//  Created by lunginspector on 8/27/26.
//

import Combine
import Foundation
import UIKit

// i hate you, apple incorporated.
// with love, lunginspector. august 28th, 2026.
enum KeypadID: String, CaseIterable {
    case one, two, three, four, five, six, seven, eight, nine, star, zero, pound
    
    var fileNames: [String] {
        switch self {
        case .one: return getFileNames(forKey: "-1-")
        case .two: return getFileNames(forKey: "-2-A B C")
        case .three: return getFileNames(forKey: "-3-D E F")
        case .four: return getFileNames(forKey: "-4-G H I")
        case .five: return getFileNames(forKey: "-5-J K L")
        case .six: return getFileNames(forKey: "-6-M N O")
        case .seven: return getFileNames(forKey: "-7-P Q R S")
        case .eight: return getFileNames(forKey: "-8-T U V")
        case .nine: return getFileNames(forKey: "-9-W X Y Z")
        case .star: return getFileNames(forKey: "-*-")
        case .zero: return getFileNames(forKey: "-0-+")
        case .pound: return getFileNames(forKey: "-#-")
        }
    }
    
    private func getFileNames(forKey key: String) -> [String] {
        let files = ["--mask.png", "--white.png", "-hi-mask.png", "-hi-white.png", "--white-bold.png", "--mask-bold.png"]
        return files.map { kp.getFileRegCode() + key + $0 }
    }
    
    func getAccentedFileName() -> String {
        let appearance = UIScreen.main.traitCollection.userInterfaceStyle
        switch appearance {
        case .light: return self.fileNames[0]
        case .dark: return self.fileNames[1]
        default: return self.fileNames[0]
        }
    }
}

enum KPSize: Int, CaseIterable {
    case defSize, small, medium, large, custom
    
    var float: CGFloat {
        switch self {
        case .small: return CGFloat(150)
        case .medium: return CGFloat(205)
        case .large: return CGFloat(225)
        default: return CGFloat(0)
        }
    }
    
    var label: String {
        switch self {
        case .defSize: return "Default"
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .custom: return "Custom"
        }
    }
}

enum KPSizeLimits {
    static let min = CGFloat(50)
    static let max = CGFloat(2500)
}

struct KeypadItem: Identifiable, Equatable {
    let id = UUID()
    var kpID: KeypadID
    var imgData = Data()
    var ogImgData = Data()
}

let emptyKeypadArray = [
    KeypadItem(kpID: KeypadID.one), KeypadItem(kpID: KeypadID.two), KeypadItem(kpID: KeypadID.three), KeypadItem(kpID: KeypadID.four), KeypadItem(kpID: KeypadID.five), KeypadItem(kpID: KeypadID.six), KeypadItem(kpID: KeypadID.seven), KeypadItem(kpID: KeypadID.eight), KeypadItem(kpID: KeypadID.nine), KeypadItem(kpID: KeypadID.star), KeypadItem(kpID: KeypadID.zero), KeypadItem(kpID: KeypadID.pound)
]

enum KPMsg {
    static let resetWarn = "You'll lose both what you're currently editing and what you've already set inside of the Phone app."
    static let applyComp = "For changes to take effect, open the Phone app and change the appearance until your custom keys show up. You can also restart your device. Do NOT force kill the Phone app!"
}

let kp = KeypadManager()
final class KeypadManager: ObservableObject {
    static let shared = KeypadManager()
    
    @Published var mpKeypad = [KeypadItem]()
    
    private var mpContainerPath = {
        if let mpContainerHash = UserDefaults.standard.value(forKey: "mpContainerHash") as? String {
            return "/var/mobile/Containers/Data/Application/\(mpContainerHash)"
        }
        return ""
    }()
    
    init() {
        if mpKeypad.isEmpty {
            mpKeypad = emptyKeypadArray
        }
    }
    
    // fun...
    func getFileRegCode() -> String {
        let tpURL = URL(fileURLWithPath: mpContainerPath).appendingPathComponent("Library/Caches/TelephonyUI-10")
        if let tpURLs = try? fm.contentsOfDirectory(at: tpURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            if let split = tpURLs.first?.lastPathComponent.split(separator: "-") {
                return split.map { String($0) }[0]
            }
        }
        return "other"
    }
    
    func updateKeypadItem(forID id: KeypadID, withData data: Data, ogData: Data? = nil) {
        if let index = mpKeypad.firstIndex(where: { $0.kpID == id }) {
            mpKeypad[index].imgData = data
            if let data = ogData {
                mpKeypad[index].ogImgData = data
            }
        }
    }
    
    func applyKeypadItems() -> Bool {
        var failed = 0
        for item in mpKeypad {
            let files = item.kpID.fileNames
            for fileName in files {
                let finalURL = URL(fileURLWithPath: mpContainerPath).appendingPathComponent("Library/Caches/TelephonyUI-10").appendingPathComponent(fileName)
                do {
                    try item.imgData.write(to: finalURL)
                } catch {
                    print("(kp) failed to write image data: \(error.localizedDescription)")
                    failed += 1
                }
            }
        }
        if failed == 0 {
            return true
        }
        return false
    }
    
    func resetKeypadItems() -> Bool {
        do {
            let filesURL = URL(fileURLWithPath: mpContainerPath).appendingPathComponent("Library/Caches/TelephonyUI-10")
            let files = try fm.contentsOfDirectory(at: filesURL, includingPropertiesForKeys: [])
            for fileURL in files {
                try fm.removeItem(at: fileURL)
            }
            clearKeypads()
            return true
        } catch {
            print("(kp) failed to reset keypad items: \(error.localizedDescription)")
        }
        return false
    }
    
    func clearKeypads() {
        for keypad in mpKeypad {
            if let index = mpKeypad.firstIndex(where: { $0.id == keypad.id }) {
                mpKeypad[index].ogImgData = Data()
                mpKeypad[index].imgData = Data()
            }
        }
    }
    
    func resizeAndRet(withData data: Data, newSize: CGFloat = CGFloat(0), customSize: CGSize? = nil, shallCircle: Bool = false, isDefault: Bool = false) -> Data {
        if let image = UIImage(data: data) {
            var width = isDefault ? image.size.width : customSize?.width ?? newSize
            var height = isDefault ? image.size.height: customSize?.height ?? newSize
            width = min(max(width, KPSizeLimits.min), KPSizeLimits.max)
            height = min(max(height, KPSizeLimits.min), KPSizeLimits.max)
            let resized = image.resized(to: CGSize(width: width, height: height), shouldCircle: shallCircle)
            if let newData = resized.pngData() {
                return newData
            }
        }
        return data
    }
    
    func getCurrentKeypads(size: KPSize = KPSize.defSize, custW: Int = 0, custH: Int = 0, saveOgData: Bool = false) {
        do {
            let filesURL = URL(fileURLWithPath: mpContainerPath).appendingPathComponent("Library/Caches/TelephonyUI-10")
            for kpId in KeypadID.allCases {
                let fileName = kpId.getAccentedFileName()
                let url = filesURL.appendingPathComponent(fileName)
                let data = try Data(contentsOf: url)
                let imgData = {
                    switch size {
                    case .defSize: return resizeAndRet(withData: data, isDefault: true)
                    case .custom: return resizeAndRet(withData: data, customSize: CGSize(width: custW, height: custH))
                    default: return resizeAndRet(withData: data, newSize: size.float)
                    }
                }()
                if saveOgData {
                    updateKeypadItem(forID: kpId, withData: imgData, ogData: imgData)
                } else {
                    updateKeypadItem(forID: kpId, withData: imgData)
                }
            }
        } catch {
            // keypads could've been reset so nothing to log here, logs are just gonna spit out nonsense
        }
    }
    
    func changeSizeOfKeypads(size: KPSize = KPSize.defSize, custW: Int = 0, custH: Int = 0) {
        for kpItem in mpKeypad {
            let data = kpItem.ogImgData
            let imgData = {
                switch size {
                case .defSize: return resizeAndRet(withData: data, isDefault: true)
                case .custom: return resizeAndRet(withData: data, customSize: CGSize(width: custW, height: custH))
                default: return resizeAndRet(withData: data, newSize: size.float)
                }
            }()
            updateKeypadItem(forID: kpItem.kpID, withData: imgData)
        }
    }
    
    func maskKeysIntoCircle(size: KPSize = KPSize.defSize, custW: Int = 0, custH: Int = 0) {
        for kpItem in mpKeypad {
            let data = kpItem.ogImgData
            let imgData = {
                switch size {
                case .defSize: return resizeAndRet(withData: data, shallCircle: true, isDefault: true)
                case .custom: return resizeAndRet(withData: data, customSize: CGSize(width: custW, height: custH), shallCircle: true)
                default: return resizeAndRet(withData: data, newSize: size.float, shallCircle: true)
                }
            }()
            updateKeypadItem(forID: kpItem.kpID, withData: imgData)
        }
    }
    
    // by far the most annoying piece of swift i've ever had to write. but, it works how it should, so i'm happy.
    // -lunginspector, 9/11/26
    func importTheme(fromURL fileURL: URL) async throws {
        let prefersWhite = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        let worker = Task.detached(priority: .userInitiated) {
            try Self.loadTheme(from: fileURL, prefersWhite: prefersWhite)
        }
        let assets = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()

        // Both keypad enums list the keys in row order.
        let keys = Dictionary(uniqueKeysWithValues: zip(KeypadID.allCases, StudioDialerKey.allCases))
        mpKeypad = mpKeypad.map { item in
            guard let key = keys[item.kpID], let data = assets[key] else { return item }
            var updated = item
            updated.imgData = data
            updated.ogImgData = data
            return updated
        }
    }

    nonisolated private static func loadTheme(from url: URL, prefersWhite: Bool) throws -> [StudioDialerKey: Data] {
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }

        let entries = try ChromatikZIP.inspect(url, allowTar: true)
        let paths = try StudioDialerFormat.assets(in: entries.filter { !$0.isDirectory }.map(\.path))
        let limit = 8 * 1024 * 1024
        let selectedPaths = Set(paths.values.flatMap { $0 })
        if let oversized = entries.first(where: { selectedPaths.contains($0.path) && $0.size > limit }) {
            throw StudioFormatError.invalidDialerAsset(oversized.path)
        }

        let staging = URL.temporaryDirectory.appendingPathComponent("Erosion-Dialer-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try ChromatikZIP.extract(url, to: staging, allowTar: true)

        let preferredSuffix = prefersWhite ? "--white.png" : "--mask.png"
        var assets: [StudioDialerKey: Data] = [:]
        for (key, variants) in paths {
            guard let preferred = variants.first(where: { $0.lowercased().hasSuffix(preferredSuffix) }) ?? variants.first
            else { continue }
            for path in variants {
                try Task.checkCancellation()
                let data = try StudioImages.read(staging.appendingPathComponent(path), limit: limit)
                guard StudioImages.isPNG(data) else { throw StudioFormatError.invalidDialerAsset(path) }
                if path == preferred { assets[key] = data }
            }
        }
        return assets
    }
}

extension UIImage {
    func resized(to size: CGSize, scale: CGFloat = 1.0, shouldCircle: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext

            if shouldCircle {
                ctx.addEllipse(in: CGRect(origin: .zero, size: size))
                ctx.clip()

                let fillScale = max(size.width / self.size.width, size.height / self.size.height)
                let drawSize = CGSize(width: self.size.width * fillScale, height: self.size.height * fillScale)
                let origin = CGPoint(
                    x: (size.width - drawSize.width) / 2,
                    y: (size.height - drawSize.height) / 2
                )
                draw(in: CGRect(origin: origin, size: drawSize))
            } else {
                draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }
}
