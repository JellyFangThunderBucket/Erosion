import Foundation
import XCTest
@testable import ChromatikCore

final class InspectorTests: XCTestCase {
    func testJSONSeparatesRawAndFormattedAndBuildsTree() {
        let input = Data(#"{"tools":["Explorer","Inspector"],"count":2}"#.utf8)
        let output = InspectorParser.parse(input, kind: .json)
        XCTAssertEqual(output.raw, String(decoding: input, as: UTF8.self))
        XCTAssertTrue(output.formatted?.contains("\n") == true)
        XCTAssertEqual(output.root?.children?.map(\.label), ["count", "tools"])
        XCTAssertEqual(output.root?.children?.last?.children?.map(\.value), ["Explorer", "Inspector"])
    }

    func testJSONRedactsNestedSensitiveValuesAndRawView() {
        let input = Data(#"{"account":{"access_token":{"value":"abc123"},"displayName":"Editor"}}"#.utf8)
        let output = InspectorParser.parse(input, kind: .json)
        XCTAssertNil(output.raw)
        XCTAssertFalse(output.formatted?.contains("abc123") ?? true)
        XCTAssertTrue(output.formatted?.contains("[REDACTED]") == true)
        XCTAssertTrue(output.formatted?.contains("Editor") == true)
        XCTAssertEqual(output.root?.children?.first?.children?.first?.value, "[REDACTED]")
    }

    func testBinaryPlistIdentifiesFormatAndDisplaysTypedValues() throws {
        let input = try PropertyListSerialization.data(
            fromPropertyList: [
                "title": "Test",
                "nested": ["flag": true],
                "privateKey": "test-key",
                "blob": Data([0xAA, 0xBB])
            ],
            format: .binary,
            options: 0
        )
        XCTAssertEqual(InspectorKind.identify(extension: "", bytes: input), .plist)
        let output = InspectorParser.parse(input, kind: .plist)
        XCTAssertNil(output.raw)
        XCTAssertTrue(output.formatted?.contains("<true/>") == true)
        XCTAssertTrue(output.formatted?.contains("Binary data, 2 bytes") == true)
        XCTAssertFalse(output.formatted?.contains("test-key") ?? true)
    }

    func testNamedKeyValueRecordAlsoRedactsItsPayload() {
        let input = Data(#"[{"key":"auth_token","value":"must-stay-private"},{"key":"theme","value":"Nord"}]"#.utf8)
        let output = InspectorParser.parse(input, kind: .json)
        XCTAssertNil(output.raw)
        XCTAssertFalse(output.formatted?.contains("must-stay-private") ?? true)
        XCTAssertTrue(output.formatted?.contains("Nord") == true)
    }

    func testXMLPreservesOrderAndRedactsAttributeIdentifiedSecrets() {
        let input = Data(#"<main label="Demo"><entry name="password">sensitive-value</entry><item>Keep me</item></main>"#.utf8)
        let output = InspectorParser.parse(input, kind: .xml)
        XCTAssertNil(output.raw)
        XCTAssertFalse(output.formatted?.contains("sensitive-value") ?? true)
        XCTAssertTrue(output.formatted?.contains("<item>Keep me</item>") == true)
        XCTAssertEqual(output.root?.children?.map(\.label), ["@label", "entry", "item"])
    }

    func testXMLRejectsDoctypeWithoutExposingDocument() {
        let input = Data(#"<!DOCTYPE root [<!ENTITY unsafe SYSTEM "file:///tmp/secret">]><root>&unsafe;</root>"#.utf8)
        let output = InspectorParser.parse(input, kind: .xml)
        XCTAssertNil(output.root)
        XCTAssertNil(output.raw)
        XCTAssertNil(output.formatted)
        XCTAssertNotNil(output.notice)
    }

    func testPlistAcceptsStandardDeclarationAndRejectsOtherDTDs() throws {
        let standard = try PropertyListSerialization.data(fromPropertyList: ["theme": "Nord"], format: .xml, options: 0)
        let accepted = InspectorParser.parse(standard, kind: .plist)
        XCTAssertEqual(accepted.root?.children?.first?.value, "Nord")
        let custom = Data(#"<!DOCTYPE plist [<!ENTITY hidden SYSTEM "file:///tmp/secret">]><plist version="1.0"><string>&hidden;</string></plist>"#.utf8)
        let rejected = InspectorParser.parse(custom, kind: .plist)
        XCTAssertNil(rejected.root)
        XCTAssertNotNil(rejected.notice)
    }

    func testMalformedAndOversizeStructuredFilesDoNotFallBackToRaw() {
        let malformed = InspectorParser.parse(Data(#"{"password":"secret""#.utf8), kind: .json)
        let truncated = InspectorParser.parse(Data(#"{"password":"secret"}"#.utf8), kind: .json, truncated: true)
        for output in [malformed, truncated] {
            XCTAssertNil(output.raw)
            XCTAssertNil(output.root)
            XCTAssertNotNil(output.notice)
        }
    }

    func testDepthLimitAndUTF16Text() throws {
        let deep = String(repeating: "[", count: 40) + "42" + String(repeating: "]", count: 40)
        let limited = InspectorParser.parse(Data(deep.utf8), kind: .json)
        XCTAssertNotNil(limited.notice)
        XCTAssertNil(limited.raw)
        let input = try XCTUnwrap("Hello, 世界".data(using: .utf16))
        XCTAssertEqual(InspectorKind.identify(extension: "", bytes: input), .text)
        XCTAssertEqual(InspectorParser.parse(input, kind: .text).raw, "Hello, 世界")
    }

    func testCredentialsAreRedactedInText() {
        let source = """
            Authorization: Bearer FAKE123456789
            aws_secret_access_key=never-show-this
            standalone-key sk-proj-abcd1234abcd1234abcd1234
            cookie: example=value
            https://user:secret@example.test
            -----BEGIN PRIVATE KEY-----
            private key material
            -----END PRIVATE KEY-----
            Text kept.
            """
        let output = InspectorPrivacy.redact(source)
        for secret in ["FAKE123456789", "never-show-this", "example=value", "user:secret", "private key material",
                       "abcd1234abcd1234abcd1234"] {
            XCTAssertFalse(output.contains(secret))
        }
        XCTAssertTrue(output.contains("example.test"))
        XCTAssertTrue(output.contains("Text kept."))
    }

    func testHexPreviewUsesOffsetAndMarksNonprintingBytes() {
        let output = InspectorParser.hex(Data([0x00, 0x41, 0x7e, 0xff]), offset: 4_096)
        XCTAssertTrue(output.hasPrefix("00001000  00 41 7E FF"))
        XCTAssertTrue(output.hasSuffix(".A~."))
    }
}
