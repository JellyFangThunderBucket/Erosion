import Combine
import Foundation

enum ChromatikLogSeverity: String, CaseIterable, Identifiable {
    case debug = "Debug"
    case info = "Info"
    case warning = "Warning"
    case error = "Error"

    var id: Self { self }

    static func classify(_ text: String) -> Self {
        let message = text.lowercased()
        if message.contains("failed") || message.contains("error") || message.contains("fatal") {
            return .error
        }
        if message.contains("warning") || message.contains("denied") || message.contains("unsupported") {
            return .warning
        }
        return message.contains("debug") ? .debug : .info
    }
}

struct ChromatikLogEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let severity: ChromatikLogSeverity
    let message: String
}

@MainActor
final class ChromatikLogStore: ObservableObject {
    static let shared = ChromatikLogStore()
    @Published private(set) var entries: [ChromatikLogEntry] = []

    private var pending = Data()
    private var discardLine = false
    private var privateKeyBlock = false
    private let entryLimit = 1_000
    private let lineLimit = 8_192

    func recordChunk(_ chunk: Data) {
        var additions: [ChromatikLogEntry] = []
        let now = Date()
        for byte in chunk {
            if byte == 0x0A {
                if discardLine {
                    additions.append(ChromatikLogEntry(timestamp: now, severity: .warning, message: "An oversized diagnostic line was omitted."))
                } else {
                    let text = String(decoding: pending, as: UTF8.self)
                    if let entry = makeEntry(text, at: now) {
                        additions.append(entry)
                    }
                }
                pending.removeAll(keepingCapacity: true)
                discardLine = false
            } else if pending.count >= lineLimit {
                discardLine = true
            } else if !discardLine {
                pending.append(byte)
            }
        }

        if !additions.isEmpty {
            entries = Array((entries + additions).suffix(entryLimit))
        }
    }

    private func makeEntry(_ text: String, at timestamp: Date) -> ChromatikLogEntry? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        let upper = line.uppercased()
        if privateKeyBlock {
            if upper.contains("-----END") && upper.contains("PRIVATE KEY-----") {
                privateKeyBlock = false
            }
            return nil
        }
        if upper.contains("-----BEGIN") && upper.contains("PRIVATE KEY-----") {
            privateKeyBlock = !(upper.contains("-----END") && upper.contains("PRIVATE KEY-----"))
            return ChromatikLogEntry(timestamp: timestamp, severity: .info, message: "[Private key redacted]")
        }

        return ChromatikLogEntry(
            timestamp: timestamp,
            severity: .classify(line),
            message: InspectorPrivacy.redact(line)
        )
    }
}
