import Foundation
import XCTest
@testable import ChromatikCore

@MainActor
final class RestorationTests: XCTestCase {
    func testReplacementKeepsOriginalAndRestorePersists() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChromatikRestorationStore(root: root)
        let asset = ChromatikAsset(kind: .dialer, id: UUID())
        let original = Data("original versions".utf8)
        let replacement = Data("replacement".utf8)
        try await store.save(original, to: asset, name: "Original", metadata: Data([1]), preview: Data([10]))
        try await store.save(replacement, to: asset, name: "New", metadata: Data([2]), preview: Data([20]))

        let changes = try await store.history()
        XCTAssertEqual(changes.map(\.action), [.updated, .created])
        let change = try XCTUnwrap(changes.first)
        let comparison = try await store.comparison(for: change.id)
        XCTAssertEqual(comparison.before?.name, "Original")
        XCTAssertEqual(comparison.after?.name, "New")
        XCTAssertEqual(comparison.before?.byteCount, original.count)
        XCTAssertEqual(comparison.after?.thumbnail, Data([20]))
        let restored = try await store.restoreBefore(change.id)
        XCTAssertTrue(restored)

        let reopened = ChromatikRestorationStore(root: root)
        let data = try await reopened.read(asset)
        let assets = try await reopened.assets(in: .dialer)
        let history = try await reopened.history()
        XCTAssertEqual(data, original)
        XCTAssertEqual(assets.first?.name, "Original")
        XCTAssertEqual(assets.first?.metadata, Data([1]))
        XCTAssertEqual(history.map(\.action), [.restored, .updated, .created])
        XCTAssertFalse(try XCTUnwrap(history.first { $0.id == change.id }).canRestore)
    }

    func testRestoreAllRecoversDeletedAndChangedCollections() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChromatikRestorationStore(root: root)
        let deleted = ChromatikAsset(kind: .wallpaper, id: UUID())
        let changed = ChromatikAsset(kind: .dialer, id: UUID())
        let unchanged = ChromatikAsset(kind: .dialer, id: UUID())
        try await store.save(Data([1]), to: deleted, name: "Deleted")
        try await store.save(Data([2]), to: changed, name: "Changed")
        try await store.save(Data([3]), to: unchanged, name: "Unchanged")
        try await store.remove(deleted)
        try await store.save(Data([4]), to: changed, name: "Changed")

        let proposedCount = try await store.restorableOriginalCount()
        let actualCount = try await store.restoreAllOriginals()
        let restoredDeleted = try await store.read(deleted)
        let restoredChanged = try await store.read(changed)
        let untouched = try await store.read(unchanged)
        let repeatedCount = try await store.restoreAllOriginals()
        XCTAssertEqual(proposedCount, 2)
        XCTAssertEqual(actualCount, 2)
        XCTAssertEqual(restoredDeleted, Data([1]))
        XCTAssertEqual(restoredChanged, Data([2]))
        XCTAssertEqual(untouched, Data([3]))
        XCTAssertEqual(repeatedCount, 0)
    }

    func testRenamingReusesPayloadAndCanBeRestored() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChromatikRestorationStore(root: root)
        let asset = ChromatikAsset(kind: .wallpaper, id: UUID())
        let package = Data([11, 22])
        try await store.save(package, to: asset, name: " First ", metadata: Data([0]), preview: Data([3]))
        try await store.rename(asset, to: "Second")
        try await store.rename(asset, to: "Second")
        try await store.save(package, to: asset, name: "Second", metadata: Data([0]), preview: Data([3]))

        let versions = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Versions"), includingPropertiesForKeys: nil)
        XCTAssertEqual(versions.count, 1)
        let revisions = try await store.history()
        let renamed = try XCTUnwrap(revisions.first)
        XCTAssertEqual(revisions.count, 2)
        let restored = try await store.restoreBefore(renamed.id)
        XCTAssertTrue(restored)
        let assets = try await store.assets(in: .wallpaper)
        XCTAssertEqual(assets.first?.name, "First")
        XCTAssertEqual(assets.first?.thumbnail, Data([3]))
    }

    func testMissingOriginalAbortsRestoreAllBeforeAnyChanges() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChromatikRestorationStore(root: root)
        let first = ChromatikAsset(kind: .dialer, id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001")))
        let second = ChromatikAsset(kind: .wallpaper, id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002")))
        try await store.save(Data([1]), to: second, name: "Second")
        let path = root.appendingPathComponent("Versions")
        let versions = try FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: nil)
        let missingSnapshot = try XCTUnwrap(versions.first)
        try await store.save(Data([2]), to: first, name: "First")
        try await store.save(Data([3]), to: first, name: "First")
        try await store.save(Data([4]), to: second, name: "Second")
        try FileManager.default.removeItem(at: missingSnapshot)
        do {
            try await store.restoreAllOriginals()
            XCTFail("Expected missing snapshot error")
        } catch ChromatikRestorationError.missingSnapshot {}
        let firstData = try await store.read(first)
        let secondData = try await store.read(second)
        let history = try await store.history()
        XCTAssertEqual(firstData, Data([3]))
        XCTAssertEqual(secondData, Data([4]))
        XCTAssertEqual(history.map(\.action), [.updated, .updated, .created, .created])
    }

    func testRejectsSymlinkAtStorageDirectory() async throws {
        let root = temporaryRoot()
        let external = temporaryRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: external)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Versions"), withDestinationURL: external)
        let store = ChromatikRestorationStore(root: root)
        do {
            try await store.save(Data([1]), to: ChromatikAsset(kind: .dialer, id: UUID()), name: "Example")
            XCTFail("Expected an invalid storage location")
        } catch ChromatikRestorationError.invalidLocation {}
        let contents = try FileManager.default.contentsOfDirectory(atPath: external.path)
        XCTAssertTrue(contents.isEmpty)
    }

    func testCorruptHistoryIsPreserved() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let history = root.appendingPathComponent("History.json")
        let invalid = Data("invalid journal".utf8)
        try invalid.write(to: history)
        let store = ChromatikRestorationStore(root: root)
        do {
            try await store.save(Data([1]), to: ChromatikAsset(kind: .wallpaper, id: UUID()), name: "Example")
            XCTFail("Expected an unreadable history error")
        } catch ChromatikRestorationError.unreadableHistory {}
        XCTAssertEqual(try Data(contentsOf: history), invalid)
    }

    func testConcurrentSavesPublishEveryRevision() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChromatikRestorationStore(root: root)
        let asset = ChromatikAsset(kind: .dialer, id: UUID())
        try await withThrowingTaskGroup(of: Void.self) { group in
            for value in UInt8(1)...8 {
                group.addTask { try await store.save(Data([value]), to: asset, name: "Version \(value)") }
            }
            try await group.waitForAll()
        }
        let history = try await store.history()
        XCTAssertEqual(Set(history.map(\.name)).count, 8)
        let creation = try XCTUnwrap(history.last)
        XCTAssertEqual(creation.action, .created)

        let removed = try await store.restoreBefore(creation.id)
        let absent = try await store.read(asset)
        let restored = try await store.restoreAllOriginals()
        let inventory = try await store.assets(in: .dialer)
        XCTAssertTrue(removed)
        XCTAssertNil(absent)
        XCTAssertEqual(restored, 1)
        XCTAssertEqual(inventory.first?.name, creation.name)
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
}
