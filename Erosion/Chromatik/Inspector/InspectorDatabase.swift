import Foundation
import SQLite3

nonisolated enum InspectorDatabase {
    static func tableNames(_ url: URL, scope: URL?) throws -> [String] {
        try open(url, scope: scope) { database in
            let statement = try prepare(
                "SELECT name FROM pragma_table_list WHERE schema = 'main' AND type = 'table' " +
                    "AND name NOT GLOB 'sqlite_*' ORDER BY name LIMIT 200", database: database
            )
            defer { sqlite3_finalize(statement) }
            var tables: [String] = []
            while try next(statement, database: database) {
                if let text = sqlite3_column_text(statement, 0) { tables.append(String(cString: text)) }
            }
            return tables
        }
    }

    static func rows(_ url: URL, scope: URL?, table: String) throws -> [InspectorNode] {
        guard !InspectorPrivacy.sensitive(table) else {
            throw SQLiteInspectionError("This table is recognized as credential storage.")
        }
        return try open(url, scope: scope) { database in
            let allowed = try prepare(
                "SELECT name FROM pragma_table_list WHERE schema = 'main' AND type = 'table' " +
                    "AND name = ?1 AND name NOT GLOB 'sqlite_*'", database: database
            )
            defer { sqlite3_finalize(allowed) }
            let bindResult = table.withCString {
                sqlite3_bind_text(allowed, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard bindResult == SQLITE_OK, try next(allowed, database: database) else {
                throw SQLiteInspectionError("The selected table is unavailable.")
            }
            let literal = table.replacingOccurrences(of: "\"", with: "\"\"")
            let statement = try prepare("SELECT * FROM main.\"\(literal)\" LIMIT 50", database: database)
            defer { sqlite3_finalize(statement) }
            var rows: [InspectorNode] = []
            let count = min(sqlite3_column_count(statement), 64)
            let names = (0..<count).map { index in
                sqlite3_column_name(statement, index).map { String(cString: $0) } ?? "Column \(index + 1)"
            }
            while try next(statement, database: database) {
                let descriptors = ["key", "name", "label", "id", "attribute"]
                let sensitiveRecord = names.enumerated().contains { index, name in
                    let column = Int32(index)
                    guard descriptors.contains(name.lowercased()), sqlite3_column_type(statement, column) == SQLITE_TEXT,
                          sqlite3_column_bytes(statement, column) <= 128,
                          let text = sqlite3_column_text(statement, column) else { return false }
                    return InspectorPrivacy.sensitive(String(cString: text))
                }
                let columns = names.enumerated().map { index, name in
                    let label = InspectorPrivacy.redact(name)
                    let hide = InspectorPrivacy.sensitive(name) || (sensitiveRecord && !descriptors.contains(name.lowercased()))
                    let value = hide
                        ? InspectorPrivacy.redaction
                        : format(statement, index: Int32(index))
                    return InspectorNode(label: label, value: value)
                }
                rows.append(InspectorNode(label: "Row \(rows.count + 1)", children: columns))
            }
            return rows
        }
    }

    private static func open<T>(_ url: URL, scope: URL?, body: (OpaquePointer) throws -> T) throws -> T {
        try InspectorFiles.read(url, scope: scope) { url, _ in
            guard var location = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw SQLiteInspectionError("The database location is invalid.")
            }
            location.queryItems = [URLQueryItem(name: "mode", value: "ro"), URLQueryItem(name: "immutable", value: "1")]
            guard let uri = location.string else { throw SQLiteInspectionError("The database location is invalid.") }
            var connection: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
            let result = sqlite3_open_v2(uri, &connection, flags, nil)
            defer { if let connection { sqlite3_close(connection) } }
            guard result == SQLITE_OK, let connection, sqlite3_db_readonly(connection, "main") == 1 else {
                throw SQLiteInspectionError("The database could not be opened read-only.")
            }
            sqlite3_limit(connection, SQLITE_LIMIT_LENGTH, 1_048_576)
            for pragma in ["PRAGMA trusted_schema=OFF", "PRAGMA query_only=ON", "PRAGMA temp_store=MEMORY"] {
                guard sqlite3_exec(connection, pragma, nil, nil, nil) == SQLITE_OK else {
                    throw SQLiteInspectionError("Read-only SQLite configuration failed.")
                }
            }
            var deadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
            return try withUnsafeMutablePointer(to: &deadline) { deadline in
                sqlite3_progress_handler(connection, 1_000, { pointer in
                    guard let pointer else { return 1 }
                    let deadline = pointer.assumingMemoryBound(to: UInt64.self).pointee
                    return Task.isCancelled || DispatchTime.now().uptimeNanoseconds > deadline ? 1 : 0
                }, deadline)
                defer { sqlite3_progress_handler(connection, 0, nil, nil) }
                return try body(connection)
            }
        }
    }

    private static func prepare(_ query: String, database: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw error(database)
        }
        return statement
    }

    private static func next(_ statement: OpaquePointer, database: OpaquePointer) throws -> Bool {
        try Task.checkCancellation()
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        case SQLITE_INTERRUPT: throw SQLiteInspectionError("SQLite inspection exceeded its time budget.")
        default: throw error(database)
        }
    }

    private static func format(_ statement: OpaquePointer, index: Int32) -> String {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_NULL: return "NULL"
        case SQLITE_BLOB: return "[BLOB, \(sqlite3_column_bytes(statement, index)) bytes]"
        default:
            guard let text = sqlite3_column_text(statement, index) else { return "" }
            let size = Int(sqlite3_column_bytes(statement, index))
            guard size <= 16_384 else { return "[Text, \(size) bytes]" }
            let buffer = UnsafeBufferPointer(start: text, count: size)
            let clean = InspectorPrivacy.redact(String(decoding: buffer, as: UTF8.self))
            return String(clean.prefix(1_024)) + (clean.count > 1_024 ? "…" : "")
        }
    }

    private static func error(_ database: OpaquePointer) -> SQLiteInspectionError {
        SQLiteInspectionError(InspectorPrivacy.redact(String(cString: sqlite3_errmsg(database))))
    }

    private struct SQLiteInspectionError: LocalizedError {
        let message: String
        var errorDescription: String? { message }

        init(_ message: String) {
            self.message = message
        }
    }
}
