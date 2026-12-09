// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CHROMATIK",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(
            name: "CArchive",
            path: "Tests/Support/CArchive",
            providers: [.apt(["libarchive-dev"])]
        ),
        .target(
            name: "ChromatikCore",
            dependencies: ["CArchive"],
            path: "Erosion/Chromatik",
            exclude: [
                "Explorer",
                "Workspace",
                "Inspector/ChromatikInspectorView.swift",
                "Inspector/InspectorDatabase.swift",
                "Inspector/InspectorFiles.swift",
                "Restoration/ChromatikRestorationView.swift",
                "Studio/ChromatikStudioView.swift",
                "Studio/StudioDialer.swift",
                "Studio/StudioDialerEditor.swift",
                "Studio/StudioDialerEditor.swift",
                "Studio/StudioLibrary.swift",
                "Tools/ChromatikLogStore.swift",
                "Tools/ChromatikToolOperations.swift",
                "Tools/ChromatikToolsView.swift",
            ],
            sources: [
                "Inspector/InspectorParsing.swift",
                "Restoration/ChromatikRestorationStore.swift",
                "Studio/StudioFormats.swift",
                "Tools/ChromatikZIP.swift",
            ],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "ChromatikTests",
            dependencies: ["ChromatikCore", "CArchive"],
            path: "Tests/ChromatikTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
