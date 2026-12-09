import Foundation
import XCTest
@testable import ChromatikCore

final class ArchiveTests: XCTestCase {
    func testWriteInspectAndExtractZIP() throws {
        try withWorkspace { workspace in
            let archive = workspace.appendingPathComponent("sample.zip")
            let output = workspace.appendingPathComponent("extracted")
            let assets = ["icons/key.png": Data([1, 2, 3]), "notes.txt": Data("example".utf8)]
            try ChromatikZIP.write(assets, to: archive)

            let entries = try ChromatikZIP.inspect(archive)
            XCTAssertEqual(entries.map(\.path), ["icons/key.png", "notes.txt"])
            XCTAssertEqual(entries.map(\.size), [3, 7])

            try ChromatikZIP.extract(archive, to: output)
            for (path, bytes) in assets {
                XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(path)), bytes)
            }
        }
    }

    func testExistingDestinationAndSymlinkRemainUntouched() throws {
        try withWorkspace { workspace in
            let archive = workspace.appendingPathComponent("sample.zip")
            let output = workspace.appendingPathComponent("extracted")
            let existing = workspace.appendingPathComponent("original")
            try Data("original".utf8).write(to: existing)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            let link = output.appendingPathComponent("notes.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: existing)
            try ChromatikZIP.write(["notes.txt": Data("replacement".utf8), "new.txt": Data()], to: archive)

            XCTAssertThrowsError(try ChromatikZIP.extract(archive, to: output))
            XCTAssertEqual(try Data(contentsOf: existing), Data("original".utf8))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), ["notes.txt"])
        }
    }

    func testRejectsCaseCollisionsAndParentConflictsOnWrite() throws {
        try withWorkspace { workspace in
            let archive = workspace.appendingPathComponent("sample.zip")
            XCTAssertThrowsError(try ChromatikZIP.write(["Icons/a": Data(), "icons/b": Data()], to: archive))
            XCTAssertThrowsError(try ChromatikZIP.write(["icons": Data(), "icons/key": Data()], to: archive))
            XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
        }
    }

    func testRejectsTraversalLinksAndBrokenCRCOnRead() throws {
        try withWorkspace { workspace in
            let archive = workspace.appendingPathComponent("malformed.zip")
            let output = workspace.appendingPathComponent("output")
            for member in [
                storedZIP("../outside.txt", body: Data()),
                storedZIP("/absolute.txt", body: Data()),
                storedZIP("C:\\drive.txt", body: Data()),
                storedZIP("link", body: Data("../outside.txt".utf8), mode: 0xA1FF),
                storedZIP("bad-crc.txt", body: Data("corrupt".utf8), wrongCRC: true)
            ] {
                try member.write(to: archive)
                XCTAssertThrowsError(try ChromatikZIP.inspect(archive))
                XCTAssertThrowsError(try ChromatikZIP.extract(archive, to: output))
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("outside.txt").path))
            }
        }
    }

    func testAcceptsAnEmptyZIP() throws {
        try withWorkspace { workspace in
            let archive = workspace.appendingPathComponent("empty.zip")
            let record = Data([0x50, 0x4B, 0x05, 0x06] + Array(repeating: 0, count: 18))
            try record.write(to: archive)
            XCTAssertEqual(try ChromatikZIP.inspect(archive), [])
        }
    }

    func testRejectsTruncatedCentralDirectory() throws {
        try withWorkspace { workspace in
            let archive = workspace.appendingPathComponent("malformed.zip")
            let truncated = storedZIP("file.txt", body: Data()).dropLast(22)
            try truncated.write(to: archive)
            XCTAssertThrowsError(try ChromatikZIP.inspect(archive))
        }
    }

    private func withWorkspace(_ body: (URL) throws -> Void) throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: workspace) }
        try body(workspace)
    }

    private func storedZIP(_ path: String, body: Data, mode: UInt32 = 0x81A4, wrongCRC: Bool = false) -> Data {
        let name = Data(path.utf8)
        let crc = wrongCRC ? 42 : crc32(body)
        let size = UInt32(body.count)
        let nameSize = UInt16(name.count)

        var result = Data()
        result.appendLE(UInt32(0x04034B50))
        result.appendLE(UInt16(20))
        result.appendLE(UInt16(0))
        result.appendLE(UInt16(0))
        result.appendLE(UInt32(0))
        result.appendLE(crc)
        result.appendLE(size)
        result.appendLE(size)
        result.appendLE(nameSize)
        result.appendLE(UInt16(0))
        result.append(name)
        result.append(body)

        let directoryOffset = UInt32(result.count)
        result.appendLE(UInt32(0x02014B50))
        result.appendLE(UInt16(0x0314))
        result.appendLE(UInt16(20))
        result.appendLE(UInt16(0))
        result.appendLE(UInt16(0))
        result.appendLE(UInt32(0))
        result.appendLE(crc)
        result.appendLE(size)
        result.appendLE(size)
        result.appendLE(nameSize)
        for _ in 0..<4 { result.appendLE(UInt16(0)) }
        result.appendLE(mode << 16)
        result.appendLE(UInt32(0))
        result.append(name)

        let directorySize = UInt32(result.count) - directoryOffset
        result.appendLE(UInt32(0x06054B50))
        result.appendLE(UInt32(0))
        result.appendLE(UInt16(1))
        result.appendLE(UInt16(1))
        result.appendLE(directorySize)
        result.appendLE(directoryOffset)
        result.appendLE(UInt16(0))
        return result
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let polynomial: UInt32 = (crc & 1 == 1) ? 0xEDB88320 : 0
                crc = (crc >> 1) ^ polynomial
            }
        }
        return ~crc
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
