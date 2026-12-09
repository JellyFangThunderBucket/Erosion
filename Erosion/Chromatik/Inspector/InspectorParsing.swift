import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

nonisolated enum InspectorKind: String, Sendable {
    case json = "JSON"
    case plist = "Property list"
    case xml = "XML"
    case html = "HTML source"
    case css = "CSS"
    case javascript = "JavaScript"
    case swift = "Swift"
    case text = "Plain text"
    case sqlite = "SQLite"
    case image = "Image"
    case binary = "Binary"

    var structured: Bool {
        self == .json || self == .plist || self == .xml
    }

    var textual: Bool {
        self != .image && self != .binary && self != .sqlite
    }

    static func identify(extension ext: String, bytes: Data, image: Bool = false) -> Self {
        if bytes.starts(with: "SQLite format 3\0".utf8) { return .sqlite }
        if bytes.starts(with: "bplist00".utf8) { return .plist }
        if image { return .image }
        switch ext.lowercased() {
        case "json", "geojson", "xcstrings": return .json
        case "plist", "stringsdict", "mobileconfig", "entitlements": return .plist
        case "xml", "svg", "xhtml", "storyboard", "xib": return .xml
        case "html", "htm": return .html
        case "css": return .css
        case "js", "mjs", "cjs", "jsx", "ts", "tsx": return .javascript
        case "swift": return .swift
        case "sqlite", "sqlite3", "db": return .sqlite
        case "txt", "md", "markdown", "log", "csv", "tsv", "yaml", "yml", "ini", "toml", "strings": return .text
        default:
            if bytes.starts(with: [0xff, 0xfe]) || bytes.starts(with: [0xfe, 0xff]) { return .text }
            if bytes.contains(0) { return .binary }
            if String(data: bytes, encoding: .utf8) != nil { return .text }
            for trim in 1...min(bytes.count, 3) {
                let tail = bytes.suffix(trim)
                guard let lead = tail.first, (0xc2...0xf4).contains(lead) else { continue }
                let expected = lead < 0xe0 ? 2 : (lead < 0xf0 ? 3 : 4)
                if trim < expected && tail.dropFirst().allSatisfy({ (0x80...0xbf).contains($0) }),
                   String(data: bytes.dropLast(trim), encoding: .utf8) != nil {
                    return .text
                }
            }
            return .binary
        }
    }
}

nonisolated enum InspectorPrivacy {
    static let redaction = "[REDACTED]"

    private static let sensitiveKeys: Set<String> = [
        "password", "passwd", "passphrase", "pwd", "secret", "clientsecret", "tokensecret",
        "token", "authtoken", "accesstoken", "refreshtoken", "idtoken", "sessiontoken",
        "authorization", "authentication", "apikey", "apiaccesskey", "appkey", "privatekey",
        "secretaccesskey", "awssecretaccesskey", "awsaccesskeyid", "awssessiontoken",
        "credential", "credentials", "cookie", "cookies", "setcookie", "sessionid",
        "session", "sessioncookie", "signingkey", "encryptionkey", "sshprivatekey"
    ]

    private static let patterns: [(NSRegularExpression, String)] = [
        (#"(?is)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\z)"#, "[REDACTED PRIVATE KEY]"),
        (#"(?im)\b((?:proxy-)?authorization|set-cookie|cookie)\s*:[^\r\n]+"#, "$1: [REDACTED]"),
        (#"(?i)\b(Bearer|Basic)\s+[a-z0-9._~+/=-]{8,}"#, "$1 [REDACTED]"),
        (#"(?i)\b(?:gh[pousr]_[a-z0-9]{15,}|github_pat_[a-z0-9_]{15,}|sk-(?:proj-)?[a-z0-9_-]{20,}|xox[baprs]-[a-z0-9-]{12,}|eyJ[a-z0-9_=-]+\.[a-z0-9_=-]+\.[a-z0-9_=-]+)\b"#, "[REDACTED]"),
        (#"(?i)\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#, "[REDACTED]"),
        (#"(?i)([a-z][a-z0-9+.-]*://)[^\s/@:]+:[^\s/@]+@"#, "$1[REDACTED]@"),
        (#"(?im)(\b(?:pass(?:word|wd|phrase)?|pwd|secret|(?:[a-z][a-z_-]*)?(?:token|password|passwd|secret|api[_-]?key|private[_-]?key|session[_-]?id|credentials?)|aws[_-]?(?:secret[_-]?)?access[_-]?key(?:[_-]?id)?)\b["']?\s*[:=]\s*)(?:"[^"\r\n]*"|'[^'\r\n]*'|[^&\s,;}<]+)"#, "$1[REDACTED]"),
        (#"(?is)(<(?:[\w.-]+:)?(?:password|passphrase|token|access[_-]?token|secret|api[_-]?key)\b[^>]*>).*?(</[^>]*>|\z)"#, "$1[REDACTED]$2")
    ].compactMap { pattern, replacement in
        (try? NSRegularExpression(pattern: pattern)).map { ($0, replacement) }
    }

    static func sensitive(_ key: String) -> Bool {
        let normalized = key.lowercased().filter { $0.isLetter || $0.isNumber }
        return sensitiveKeys.contains(normalized) ||
            ["password", "passwords", "passwd", "token", "tokens", "apikey", "privatekey", "credential", "credentials",
             "secret", "secrets", "cookie", "cookies", "sessionid"]
                .contains { normalized.hasSuffix($0) }
    }

    static func sensitiveFilename(_ name: String) -> Bool {
        let value = name.lowercased()
        let ext = (value as NSString).pathExtension
        return value == ".env" || value.hasPrefix(".env.") ||
            ["id_rsa", "id_ed25519", "id_ecdsa", ".netrc", ".git-credentials",
             "credentials", "credentials.json", "secrets.json", ".npmrc", ".pypirc"].contains(value) ||
            ["key", "pem", "p12", "pfx", "mobileprovision", "keychain", "keychain-db"].contains(ext)
    }

    static func redact(_ text: String) -> String {
        patterns.reduce(text) { result, rule in
            rule.0.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: rule.1
            )
        }
    }
}

nonisolated struct InspectorNode: Identifiable, Sendable {
    var id = UUID()
    var label: String
    var value: String?
    var children: [Self]?
}

nonisolated struct InspectorParsed: Sendable {
    var raw: String?
    var formatted: String?
    var root: InspectorNode?
    var notice: String?
}

nonisolated enum InspectorParser {
    static let previewLimit = 2 * 1024 * 1024
    private static let maxDepth = 32
    private static let maxNodes = 5_000
    private static let maxScalarLength = 32_768

    static func parse(_ data: Data, kind: InspectorKind, truncated: Bool = false) -> InspectorParsed {
        guard kind.textual else { return InspectorParsed() }
        if truncated && kind.structured {
            return InspectorParsed(notice: "Structured decoding is available for files up to 2 MB.")
        }
        if kind.structured {
            do {
                switch kind {
                case .json: return try parseStructured(data, asJSON: true)
                case .plist: return try parseStructured(data, asJSON: false)
                case .xml: return try parseXML(data)
                default: break
                }
            } catch {
                return InspectorParsed(notice: "The file could not be decoded as \(kind.rawValue).")
            }
        }
        guard let source = decode(data, truncated: truncated) else {
            return InspectorParsed(notice: "The file does not use a supported text encoding.")
        }
        return InspectorParsed(
            raw: InspectorPrivacy.redact(source),
            notice: truncated ? "Source preview is limited to the first 2 MB." : nil
        )
    }

    static func decode(_ data: Data, truncated: Bool = false) -> String? {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: truncated && !data.count.isMultiple(of: 2) ? data.dropLast() : data, encoding: .utf16)
        }
        if truncated { return String(decoding: data, as: UTF8.self) }
        return String(data: data, encoding: .utf8)
    }

    static func hex(_ data: Data, offset: Int = 0) -> String {
        stride(from: 0, to: data.count, by: 16).map { index in
            let bytes = data.dropFirst(index).prefix(16)
            let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            let characters = bytes.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }
            return String(format: "%08llX", Int64(offset + index)) + "  " +
                hex.padding(toLength: 47, withPad: " ", startingAt: 0) + "  " + characters.joined()
        }.joined(separator: "\n")
    }

    private static func parseStructured(_ data: Data, asJSON: Bool) throws -> InspectorParsed {
        if !asJSON, !data.starts(with: "bplist00".utf8) {
            let standardDoctype = #"<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">"#
            guard let source = decode(data),
                  isSafeXML(source.replacingOccurrences(of: standardDoctype, with: "")) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        let object = try asJSON
            ? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            : PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        var state = StructureBudget(remaining: maxNodes)
        let (node, safe) = summarize(object, label: "Root", depth: 0, state: &state)
        let formatted: String?
        if asJSON {
            let result = try JSONSerialization.data(
                withJSONObject: safe, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            formatted = String(data: result, encoding: .utf8)
        } else {
            let result = try PropertyListSerialization.data(fromPropertyList: safe, format: .xml, options: 0)
            formatted = String(data: result, encoding: .utf8)
        }
        let source = state.redacted ? nil : decode(data).map(InspectorPrivacy.redact)
        return InspectorParsed(
            raw: source, formatted: formatted, root: node,
            notice: state.limited ? "The structured preview reached its depth or value limit." : nil
        )
    }

    private struct StructureBudget {
        var remaining: Int
        var remainingText = previewLimit
        var redacted = false
        var limited = false

        mutating func text(_ value: String) -> String {
            let count = min(value.utf8.count, maxScalarLength, remainingText)
            remainingText -= count
            if count < value.utf8.count {
                limited = true
                redacted = true
                return "[Value exceeds preview limit]"
            }
            return value
        }
    }

    private static func summarize(
        _ object: Any, label: String, depth: Int, state: inout StructureBudget
    ) -> (InspectorNode, Any) {
        state.remaining -= 1
        let displayLabel = InspectorPrivacy.redact(state.text(label))
        if label != displayLabel { state.redacted = true }
        if InspectorPrivacy.sensitive(label) {
            state.redacted = true
            return (InspectorNode(label: displayLabel, value: InspectorPrivacy.redaction), InspectorPrivacy.redaction)
        }
        if depth >= maxDepth {
            state.limited = true
            state.redacted = true
            let limited = "[Depth limit]"
            return (InspectorNode(label: displayLabel, value: limited), limited)
        }
        if let dictionary = object as? [String: Any] {
            var nodes: [InspectorNode] = []
            var safe: [String: Any] = [:]
            let descriptors = ["key", "name", "label", "id", "attribute"]
            let sensitiveRecord = dictionary.contains { key, value in
                descriptors.contains(key.lowercased()) && (value as? String).map(InspectorPrivacy.sensitive) == true
            }
            for key in dictionary.keys.sorted() {
                guard state.remaining > 0, state.remainingText > 0 else {
                    state.limited = true
                    state.redacted = true
                    break
                }
                guard let value = dictionary[key] else { continue }
                let hide = sensitiveRecord && !descriptors.contains(key.lowercased())
                if hide { state.redacted = true }
                let (child, result) = summarize(hide ? InspectorPrivacy.redaction : value, label: key, depth: depth + 1, state: &state)
                nodes.append(child)
                safe[child.label] = result
            }
            return (InspectorNode(label: displayLabel, value: "\(dictionary.count) keys", children: nodes), safe)
        }
        if let array = object as? [Any] {
            var nodes: [InspectorNode] = []
            var safe: [Any] = []
            for (index, value) in array.enumerated() {
                guard state.remaining > 0, state.remainingText > 0 else {
                    state.limited = true
                    state.redacted = true
                    break
                }
                let (child, result) = summarize(value, label: "[\(index)]", depth: depth + 1, state: &state)
                nodes.append(child)
                safe.append(result)
            }
            return (InspectorNode(label: displayLabel, value: "\(array.count) items", children: nodes), safe)
        }
        if let value = object as? String {
            let safe = InspectorPrivacy.redact(state.text(value))
            if safe != value { state.redacted = true }
            return (InspectorNode(label: displayLabel, value: safe), safe)
        }
        if let bytes = object as? Data {
            state.redacted = true
            let value = "[Binary data, \(bytes.count) bytes]"
            return (InspectorNode(label: displayLabel, value: value), value)
        }
        if let date = object as? Date {
            return (InspectorNode(label: displayLabel, value: ISO8601DateFormatter().string(from: date)), date)
        }
        let value: String
        if object is NSNull {
            value = "null"
        } else {
            value = String(describing: object)
        }
        return (InspectorNode(label: displayLabel, value: value), object)
    }

    private static func parseXML(_ data: Data) throws -> InspectorParsed {
        guard let source = decode(data), isSafeXML(source) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let delegate = InspectorXML()
        parser.delegate = delegate
        guard parser.parse(), let root = delegate.root else { throw CocoaError(.fileReadCorruptFile) }
        return InspectorParsed(
            raw: delegate.redacted ? nil : InspectorPrivacy.redact(source),
            formatted: root.formatted(),
            root: root.inspectorNode,
            notice: delegate.limited ? "The XML preview reached its depth or value limit." : nil
        )
    }

    private static func isSafeXML(_ source: String) -> Bool {
        !source.contains("\0") &&
            source.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil &&
            source.range(of: "<!ENTITY", options: .caseInsensitive) == nil
    }

    private final class InspectorXML: NSObject, XMLParserDelegate {
        var root: Element?
        var stack: [Element] = []
        var redacted = false
        var limited = false
        private var nodes = 0
        private var skippedDepth = 0

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName: String?, attributes attributeDict: [String: String]
        ) {
            guard skippedDepth == 0, nodes < maxNodes, stack.count < maxDepth else {
                skippedDepth += 1
                limited = true
                redacted = true
                return
            }
            nodes += 1
            let name = qualifiedName ?? elementName
            let localName = name.split(separator: ":").last.map(String.init) ?? name
            let sensitive = stack.last?.sensitive == true || InspectorPrivacy.sensitive(localName) ||
                attributeDict.contains { key, value in
                    ["key", "name", "id"].contains(key.lowercased()) && InspectorPrivacy.sensitive(value)
                }
            let attributes = attributeDict.mapValues { InspectorPrivacy.redact(String($0.prefix(maxScalarLength))) }
            let element = Element(name: name, sensitive: sensitive)
            for key in attributes.keys.sorted().prefix(maxNodes - nodes) {
                guard let value = attributes[key] else { continue }
                nodes += 1
                element.attributes.append((key, InspectorPrivacy.sensitive(key) || sensitive ? InspectorPrivacy.redaction : value))
            }
            if element.attributes.count < attributes.count { limited = true }
            if sensitive || limited || attributes != attributeDict ||
                element.attributes.contains(where: { $0.1 == InspectorPrivacy.redaction }) {
                redacted = true
            }
            if let parent = stack.last { parent.parts.append(.element(element)) } else { root = element }
            stack.append(element)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard skippedDepth == 0, let element = stack.last, !element.sensitive else { return }
            let capacity = max(0, maxScalarLength - element.textLength)
            let value = String(string.prefix(capacity))
            if value.count < string.count {
                limited = true
                redacted = true
            }
            guard !value.isEmpty else { return }
            element.textLength += value.count
            if case let .text(previous)? = element.parts.last {
                element.parts[element.parts.count - 1] = .text(previous + value)
            } else {
                element.parts.append(.text(value))
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let string = String(data: CDATABlock, encoding: .utf8) {
                self.parser(parser, foundCharacters: string)
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if skippedDepth > 0 {
                skippedDepth -= 1
                return
            }
            guard let element = stack.popLast() else { return }
            var safe: [Element.Part] = []
            for part in element.parts {
                if case let .text(value) = part {
                    let clean = InspectorPrivacy.redact(value)
                    if clean != value { redacted = true }
                    safe.append(.text(clean))
                } else {
                    safe.append(part)
                }
            }
            element.parts = element.sensitive ? [.text(InspectorPrivacy.redaction)] : safe
        }
    }

    private final class Element {
        enum Part {
            case text(String)
            case element(Element)
        }

        let name: String
        let sensitive: Bool
        var attributes: [(String, String)] = []
        var parts: [Part] = []
        var textLength = 0

        init(name: String, sensitive: Bool) {
            self.name = name
            self.sensitive = sensitive
        }

        var inspectorNode: InspectorNode {
            var nodes = attributes.map { InspectorNode(label: "@" + $0.0, value: $0.1) }
            var text = ""
            for part in parts {
                switch part {
                case let .element(element): nodes.append(element.inspectorNode)
                case let .text(value): text += value
                }
            }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return InspectorNode(label: name, value: value.isEmpty ? nil : value, children: nodes.isEmpty ? nil : nodes)
        }

        func formatted(level: Int = 0, inline: Bool = false) -> String {
            let indent = inline ? "" : String(repeating: "  ", count: level)
            let attrs = attributes.map { " \($0.0)=\"\(Self.escape($0.1))\"" }.joined()
            let opening = indent + "<" + name + attrs
            if parts.isEmpty { return opening + "/>" }
            let elements = parts.compactMap { part -> Element? in
                if case let .element(element) = part { return element }
                return nil
            }
            let mixed = parts.contains {
                if case let .text(value) = $0 { return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                return false
            }
            let ending = "</" + name + ">"
            if !inline && !mixed && !elements.isEmpty {
                return opening + ">\n" + elements.map { $0.formatted(level: level + 1) }.joined(separator: "\n") +
                    "\n" + indent + ending
            }
            return opening + ">" + parts.map {
                switch $0 {
                case let .text(text): return Self.escape(text)
                case let .element(element): return element.formatted(level: level + 1, inline: true)
                }
            }.joined() + ending
        }

        private static func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
    }
}
