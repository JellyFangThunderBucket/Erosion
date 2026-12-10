import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChromatikInspectorView: View {
    var file: URL? = nil
    var accessRoot: URL? = nil
    var onOpen: (URL) -> Void = { _ in }

    @Environment(\.chromatikAppearance) private var appearance
    @State private var imported: URL?
    @State private var snapshot: Snapshot?
    @State private var mode: Mode = .metadata
    @State private var sourceStyle: SourceStyle = .formatted
    @State private var parsed: InspectorParsed?
    @State private var sourceLines: [Int: [CodeLine]] = [:]
    @State private var image: UIImage?
    @State private var hexLines: [CodeLine] = []
    @State private var hexOffset = 0
    @State private var revealHex = false
    @State private var confirmHex = false
    @State private var tables: [String] = []
    @State private var table: String?
    @State private var rows: [InspectorNode] = []
    @State private var query = ""
    @State private var searchRequest: SearchRequest?
    @State private var searchResult: InspectorSearchResult?
    @State private var searchNotice: String?
    @State private var showSearch = false
    @State private var comparison: InspectorComparison?
    @State private var comparisonName = ""
    @State private var comparisonURL: URL?
    @State private var picker: PickerAction?
    @State private var showPicker = false
    @State private var export: Report?
    @State private var showExporter = false
    @State private var fileError: String?
    @State private var contentError: String?
    @State private var alert: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            if let snapshot {
                header(snapshot)
                if showSearch { searchBar(snapshot) }
                Divider()
                if let comparison {
                    comparisonView(comparison)
                } else if let searchResult {
                    searchView(searchResult)
                } else if busy || searchRequest != nil || comparisonURL != nil {
                    ProgressView("Reading file…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let contentError, mode != .sqlite {
                    ContentUnavailableView("Preview unavailable", systemImage: "exclamationmark.circle", description: Text(contentError))
                } else {
                    panel(snapshot)
                }
            } else if let fileError {
                ContentUnavailableView {
                    Label("File unavailable", systemImage: "lock.doc")
                } description: {
                    Text(fileError)
                } actions: {
                    Button("Open File") { startPicker(.open) }.buttonStyle(.bordered)
                }
            } else if target != nil {
                ProgressView("Reading metadata…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Inspect a file", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text("Choose a file here or open one from Explorer.")
                } actions: {
                    Button("Open File") { startPicker(.open) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .chromatikWorkspace()
        .navigationTitle("Inspector")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Open File", systemImage: "folder") { startPicker(.open) }
                    if let snapshot {
                        if snapshot.info.kind.textual && !snapshot.info.sensitive {
                            Button("Find in File", systemImage: "magnifyingglass") { showSearch.toggle() }
                        }
                        if !snapshot.info.sensitive {
                            Button("Compare With File", systemImage: "rectangle.split.2x1") { startPicker(.compare) }
                        }
                        Button("Export Local Report", systemImage: "square.and.arrow.down") { prepareReport(snapshot) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Inspector commands")
                }
            }
        }
        .chromatikSingleFileImporter(isPresented: $showPicker, allowedContentTypes: [.data], asCopy: false) { result in
            let action = picker
            picker = nil
            switch result {
            case let .success(url):
                switch action {
                case .open:
                    imported = url
                    onOpen(url)
                case .compare:
                    comparisonURL = url
                case nil: break
                }
            case let .failure(error): alert = InspectorPrivacy.redact(error.localizedDescription)
            }
        }
        .fileExporter(isPresented: $showExporter, document: export, contentType: .plainText, defaultFilename: "CHROMATIK Inspection") { result in
            if case let .failure(error) = result { alert = InspectorPrivacy.redact(error.localizedDescription) }
            export = nil
        }
        .confirmationDialog("Reveal raw file bytes?", isPresented: $confirmHex, titleVisibility: .visible) {
            Button("Reveal Bytes") { revealHex = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Hexadecimal previews can contain private data. Choose this only for files you are comfortable viewing.")
        }
        .alert("Inspector", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK") { alert = nil }
        } message: {
            Text(alert ?? "")
        }
        .onChange(of: file) { _, updated in
            if updated != imported { imported = nil }
        }
        .task(id: target) { await loadMetadata(target) }
        .task(id: work) { await loadPanel(work) }
        .task(id: searchRequest) { await runSearch(searchRequest) }
        .task(id: comparisonURL) { await runComparison(comparisonURL) }
    }

    private var target: Target? {
        if let imported { return Target(url: imported, scope: nil) }
        if let file { return Target(url: file, scope: accessRoot) }
        return nil
    }

    private var work: Work? {
        guard let snapshot else { return nil }
        return Work(snapshot: snapshot, mode: mode, table: table, revealHex: revealHex, offset: hexOffset)
    }

    private func startPicker(_ action: PickerAction) {
        picker = action
        showPicker = true
    }

    private func header(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: snapshot.info.kind == .image ? "photo" : "doc.text")
                    .font(.title3).foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.name).font(.headline).lineLimit(1)
                    Text(snapshot.info.kind.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "lock").font(.caption).accessibilityLabel("Read only")
            }
            if !snapshot.info.sensitive {
                Picker("View", selection: $mode) {
                    Text("Info").tag(Mode.metadata)
                    if snapshot.info.kind.textual { Text("Source").tag(Mode.source) }
                    if snapshot.info.kind.structured { Text("Tree").tag(Mode.tree) }
                    if snapshot.info.kind == .image { Text("Image").tag(Mode.image) }
                    if snapshot.info.kind == .sqlite { Text("Tables").tag(Mode.sqlite) }
                    Text("Hex").tag(Mode.hex)
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _, newValue in
                    comparison = nil
                    comparisonURL = nil
                    clearSearch()
                    if newValue != .hex { revealHex = false }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func searchBar(_ snapshot: Snapshot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search file text", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { submitSearch(snapshot) }
            if !query.isEmpty {
                Button("Search") { submitSearch(snapshot) }.buttonStyle(.bordered)
            }
            Button {
                showSearch = false
                clearSearch()
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .accessibilityLabel("Close search")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func panel(_ snapshot: Snapshot) -> some View {
        switch mode {
        case .metadata:
            List {
                Section("File") {
                    ForEach(snapshot.details, id: \.0) { label, value in
                        detail(label, value)
                    }
                }
                if snapshot.info.sensitive {
                    Section { Text("This file is recognized as a credential container. Only metadata is available.") }
                }
            }.listStyle(.insetGrouped)
        case .source:
            sourceView(snapshot.info.kind)
        case .tree:
            if let root = parsed?.root {
                List {
                    if let notice = parsed?.notice {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                    }
                    OutlineGroup([root], children: \.children) { node in
                        treeRow(node)
                    }
                }.listStyle(.plain)
            } else {
                ContentUnavailableView("Tree unavailable", systemImage: "list.bullet.indent", description: Text(parsed?.notice ?? "The document has no structured preview."))
            }
        case .image:
            if let image {
                ScrollView {
                    Image(uiImage: image)
                        .resizable().scaledToFit().padding()
                        .accessibilityLabel(snapshot.name)
                }
            }
        case .sqlite:
            databaseView
        case .hex:
            hexView(snapshot)
        }
    }

    @ViewBuilder
    private func sourceView(_ kind: InspectorKind) -> some View {
        if let parsed, parsed.formatted != nil || parsed.raw != nil {
            if parsed.formatted != nil && parsed.raw != nil {
                Picker("Source style", selection: $sourceStyle) {
                    ForEach(SourceStyle.allCases) { style in Text(style.title).tag(style) }
                }
                .pickerStyle(.segmented).padding(12)
            } else if parsed.formatted != nil {
                Text("Formatted preview").font(.caption).foregroundStyle(.secondary).padding(8)
            }
            if let notice = parsed.notice {
                Text(notice).font(.caption).foregroundStyle(.secondary).padding(8)
            }
            let style: SourceStyle = parsed.formatted == nil ? .raw : (parsed.raw == nil ? .formatted : sourceStyle)
            if let lines = sourceLines[style.rawValue] {
                codePanel(lines, kind: kind)
            }
        } else {
            ContentUnavailableView("Source unavailable", systemImage: "curlybraces", description: Text(parsed?.notice ?? "The file has no readable source."))
        }
    }

    private var databaseView: some View {
        List {
            Section("Read-only SQLite snapshot") {
                Text("Showing up to 200 tables, 50 rows per table and 64 columns per row. Uncheckpointed writes may be absent.")
                    .font(.caption).foregroundStyle(.secondary)
                if tables.isEmpty {
                    Text("No ordinary tables found").foregroundStyle(.secondary)
                } else {
                    Picker("Table", selection: $table) {
                        Text("Choose a table").tag(String?.none)
                        ForEach(tables, id: \.self) { name in
                            Text(InspectorPrivacy.redact(name)).tag(Optional(name))
                        }
                    }
                }
            }
            if let contentError {
                Section { Label(contentError, systemImage: "exclamationmark.circle") }
            }
            if table != nil, contentError == nil {
                Section("Rows") {
                    if rows.isEmpty {
                        Text("No rows").foregroundStyle(.secondary)
                    } else {
                        OutlineGroup(rows, children: \.children) { node in treeRow(node) }
                    }
                }
            }
        }.listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func hexView(_ snapshot: Snapshot) -> some View {
        if revealHex {
            HStack {
                Button("Previous", systemImage: "chevron.left") { hexOffset -= Self.hexPageSize }
                    .labelStyle(.iconOnly)
                    .disabled(hexOffset == 0)
                Spacer()
                Text("Offset " + String(format: "0x%08llX", Int64(hexOffset))).font(.caption.monospaced())
                Spacer()
                Button("Next", systemImage: "chevron.right") { hexOffset += Self.hexPageSize }
                    .labelStyle(.iconOnly)
                    .disabled(hexOffset + Self.hexPageSize >= (snapshot.info.byteCount ?? 0))
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if hexLines.isEmpty {
                ContentUnavailableView("Empty file", systemImage: "doc")
            } else {
                codePanel(hexLines, kind: .binary, showNumbers: false)
            }
        } else {
            ContentUnavailableView {
                Label("Hexadecimal preview", systemImage: "number.square")
            } description: {
                Text("Inspect the raw bytes of this file in 4 KB pages.")
            } actions: {
                Button("Show Hex Preview") { confirmHex = true }.buttonStyle(.bordered)
            }
        }
    }

    private func codePanel(_ lines: [CodeLine], kind: InspectorKind, showNumbers: Bool = true) -> some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    HStack(alignment: .top, spacing: 12) {
                        if showNumbers {
                            Text(line.id.formatted(.number.grouping(.never))).foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .trailing)
                                .accessibilityHidden(true)
                        }
                        if kind == .binary {
                            Text(line.text)
                        } else {
                            Text(InspectorCodeColor.highlight(line.text, kind: kind, palette: appearance.palette))
                                .textSelection(.enabled)
                        }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .padding(.vertical, 3)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(appearance.palette.panel)
    }

    private func treeRow(_ node: InspectorNode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(node.label).font(.system(.subheadline, design: .monospaced))
            if let value = node.value {
                Text(value).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(3).textSelection(.enabled)
            }
        }
        .contextMenu {
            Button("Copy Value", systemImage: "doc.on.doc") { copy(node.value ?? node.label) }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
        }
        .contextMenu {
            Button("Copy \(label)", systemImage: "doc.on.doc") { copy(value) }
        }
    }

    private func searchView(_ result: InspectorSearchResult) -> some View {
        List {
            Section {
                if let searchNotice { Text(searchNotice).font(.caption).foregroundStyle(.secondary) }
                if result.reachedLimit { Text("Showing the first 100 matches.").font(.caption).foregroundStyle(.secondary) }
                if result.skippedLines > 0 {
                    Text("Skipped \(result.skippedLines) lines over 1 MB.").font(.caption).foregroundStyle(.secondary)
                }
                if result.matches.isEmpty { Text("No matches").foregroundStyle(.secondary) }
                ForEach(result.matches) { match in
                    detail("Line \(match.id)", match.excerpt)
                }
            } header: {
                HStack {
                    Text("Search results")
                    Spacer()
                    Button("Close") { clearSearch() }
                }
            }
        }.listStyle(.plain)
    }

    private func comparisonView(_ comparison: InspectorComparison) -> some View {
        List {
            Section {
                Label(
                    comparison.equal ? "Files are identical" : "Files differ",
                    systemImage: comparison.equal ? "equal.circle" : "rectangle.split.2x1"
                )
                if let offset = comparison.firstDifference {
                    detail("First differing byte", String(format: "0x%08llX", Int64(offset)))
                }
                detail(snapshot?.name ?? "First file", comparison.leftDigest)
                detail(comparisonName, comparison.rightDigest)
            } header: {
                HStack {
                    Text("SHA-256 comparison")
                    Spacer()
                    Button("Close") {
                        self.comparison = nil
                        comparisonURL = nil
                    }
                }
            }
            if !comparison.changes.isEmpty {
                Section("Text differences") {
                    Text("Up to 100 changes from the first 500 lines of each redacted text preview.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(comparison.changes) { change in
                        if let removed = change.removed { detail("Removed from first file", removed) }
                        if let inserted = change.inserted { detail("Added in second file", inserted) }
                    }
                }
            }
        }.listStyle(.plain)
    }

    private func loadMetadata(_ target: Target?) async {
        snapshot = nil
        parsed = nil
        sourceLines = [:]
        image = nil
        hexLines = []
        hexOffset = 0
        revealHex = false
        table = nil
        tables = []
        rows = []
        fileError = nil
        contentError = nil
        showSearch = false
        clearSearch()
        comparison = nil
        comparisonURL = nil
        mode = .metadata
        guard let target else { return }
        do {
            let info = try await InspectorFiles.perform { try InspectorFiles.info(target.url, scope: target.scope) }
            try Task.checkCancellation()
            snapshot = Snapshot(target: target, info: info)
        } catch {
            guard !Task.isCancelled else { return }
            fileError = InspectorPrivacy.redact(error.localizedDescription)
        }
    }

    private func loadPanel(_ work: Work?) async {
        busy = false
        contentError = nil
        guard let work, !work.snapshot.info.sensitive else { return }
        let target = work.snapshot.target
        let kind = work.snapshot.info.kind
        guard work.mode != .metadata else { return }
        guard work.mode != .hex || work.revealHex else { return }
        busy = true
        defer { if !Task.isCancelled { busy = false } }
        do {
            switch work.mode {
            case .metadata: break
            case .source, .tree:
                if parsed == nil {
                    let result = try await InspectorFiles.perform {
                        let parsed = try InspectorFiles.parse(target.url, scope: target.scope, kind: kind)
                        let raw = CodeLine.lines(parsed.raw)
                        let formatted = CodeLine.lines(parsed.formatted)
                        return (parsed, raw, formatted)
                    }
                    try Task.checkCancellation()
                    parsed = result.0
                    sourceLines = [SourceStyle.raw.rawValue: result.1, SourceStyle.formatted.rawValue: result.2]
                }
            case .image:
                let thumbnail = try await InspectorFiles.perform { try InspectorFiles.image(target.url, scope: target.scope) }
                try Task.checkCancellation()
                guard let decoded = UIImage(data: thumbnail) else { throw CocoaError(.fileReadCorruptFile) }
                image = decoded
            case .hex:
                let lines = try await InspectorFiles.perform {
                    CodeLine.lines(try InspectorFiles.hex(
                        target.url, scope: target.scope, offset: work.offset, count: Self.hexPageSize
                    ))
                }
                try Task.checkCancellation()
                hexLines = lines
            case .sqlite:
                if let table = work.table {
                    rows = []
                    let values = try await InspectorFiles.perform { try InspectorDatabase.rows(target.url, scope: target.scope, table: table) }
                    try Task.checkCancellation()
                    rows = values
                } else {
                    let names = try await InspectorFiles.perform { try InspectorDatabase.tableNames(target.url, scope: target.scope) }
                    try Task.checkCancellation()
                    tables = names
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            contentError = InspectorPrivacy.redact(error.localizedDescription)
        }
    }

    private func submitSearch(_ snapshot: Snapshot) {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return }
        comparison = nil
        comparisonURL = nil
        searchRequest = SearchRequest(target: snapshot.target, kind: snapshot.info.kind, query: phrase)
    }

    private func clearSearch() {
        searchRequest = nil
        searchResult = nil
        searchNotice = nil
    }

    private func runSearch(_ request: SearchRequest?) async {
        guard let request else { return }
        searchResult = nil
        do {
            let (result, notice) = try await InspectorFiles.perform { () -> (InspectorSearchResult, String?) in
                let target = request.target
                if !request.kind.structured {
                    do {
                        return (try InspectorFiles.search(request.query, url: target.url, scope: target.scope), nil)
                    } catch InspectorFileError.unsupportedSearchEncoding {}
                }
                let data = try InspectorFiles.parse(target.url, scope: target.scope, kind: request.kind)
                guard let text = data.formatted ?? data.raw else {
                    return (InspectorSearchResult(), data.notice ?? "This file has no searchable text preview.")
                }
                var result = InspectorSearchResult()
                var line = 0
                text.enumerateLines { value, stop in
                    line += 1
                    if let snippet = InspectorFiles.searchedExcerpt(value, query: request.query) {
                        result.matches.append(.init(id: line, excerpt: snippet))
                        stop = result.matches.count == 100
                        result.reachedLimit = stop
                    }
                }
                return (result, request.kind.structured ? "Searched the structured preview." : "Searched the loaded text preview.")
            }
            try Task.checkCancellation()
            searchNotice = notice
            searchResult = result
        } catch {
            guard !Task.isCancelled else { return }
            searchRequest = nil
            alert = InspectorPrivacy.redact(error.localizedDescription)
        }
    }

    private func runComparison(_ second: URL?) async {
        guard let second, let snapshot else { return }
        comparison = nil
        let target = snapshot.target
        let firstKind = snapshot.info.kind
        clearSearch()
        do {
            let result = try await InspectorFiles.perform {
                let info = try InspectorFiles.info(second, scope: nil)
                guard !info.sensitive else { throw InspectorFileError.sensitiveFile }
                return try InspectorFiles.compare(target.url, scope: target.scope, firstKind: firstKind, with: second, secondKind: info.kind)
            }
            try Task.checkCancellation()
            comparisonName = InspectorPrivacy.redact(second.lastPathComponent)
            comparison = result
        } catch {
            guard !Task.isCancelled else { return }
            comparisonURL = nil
            alert = InspectorPrivacy.redact(error.localizedDescription)
        }
    }

    private func prepareReport(_ snapshot: Snapshot) {
        var contents = snapshot.details
            .filter { $0.0 != "Path" }
            .map { "\($0.0)\t\($0.1)" }
            .joined(separator: "\n")
        if let comparison {
            contents += "\n\nSHA-256 Comparison\n\(comparison.leftDigest)\n\(comparison.rightDigest)"
        } else if !snapshot.info.sensitive, let source = parsed?.formatted ?? parsed?.raw, mode == .source || mode == .tree {
            contents += "\n\n" + source
        }
        export = Report(text: InspectorPrivacy.redact(contents))
        showExporter = true
    }

    private func copy(_ value: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: InspectorPrivacy.redact(value)]],
            options: [.localOnly: true]
        )
    }

    private nonisolated static let hexPageSize = 4_096

    private enum PickerAction { case open, compare }
    private enum Mode: Hashable, Sendable { case metadata, source, tree, image, sqlite, hex }

    private enum SourceStyle: Int, Identifiable, CaseIterable {
        case raw, formatted
        var id: Int { rawValue }
        var title: String { self == .raw ? "Raw" : "Formatted" }
    }

    private struct Target: Hashable, Sendable {
        let url: URL
        let scope: URL?
    }

    private struct Snapshot: Sendable, Hashable {
        let target: Target
        let info: InspectorFileInfo

        var name: String { InspectorPrivacy.redact(target.url.lastPathComponent) }

        var details: [(String, String)] {
            var details = [
                ("Name", name),
                ("Path", InspectorPrivacy.redact(target.url.path)),
                ("Format", info.kind.rawValue)
            ]
            if let size = info.byteCount { details.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))) }
            if let type = info.type { details.append(("Content type", type)) }
            if let modified = info.modified { details.append(("Modified", modified.formatted())) }
            if let created = info.created { details.append(("Created", created.formatted())) }
            if let dimensions = info.dimensions { details.append(("Dimensions", dimensions)) }
            return details
        }
    }

    private struct Work: Hashable, Sendable {
        let snapshot: Snapshot
        let mode: Mode
        let table: String?
        let revealHex: Bool
        let offset: Int
    }

    private struct SearchRequest: Hashable, Sendable {
        let target: Target
        let kind: InspectorKind
        let query: String
        let id = UUID()
    }

    private nonisolated struct CodeLine: Identifiable, Sendable {
        let id: Int
        let text: String

        static func lines(_ value: String?) -> [Self] {
            guard let value else { return [] }
            let fragments = value.split(maxSplits: 4_000, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            var lines = fragments.prefix(4_000).enumerated().map {
                let display = String($0.element.prefix(1_600))
                return Self(id: $0.offset + 1, text: display + (display.count < $0.element.count ? "…" : ""))
            }
            if fragments.count > 4_000 {
                lines.append(Self(id: 4_001, text: "Preview limited to 4,000 lines."))
            }
            return lines
        }
    }

    private nonisolated struct Report: FileDocument {
        static let readableContentTypes: [UTType] = [.plainText]
        let text: String

        init(text: String) { self.text = text }

        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.text = text
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: Data(text.utf8))
        }
    }
}

private enum InspectorCodeColor {
    private static let keywords = try? NSRegularExpression(
        pattern: #"\b(?:actor|async|await|break|case|catch|class|const|default|else|enum|export|extension|false|for|func|function|guard|if|import|in|init|let|nil|null|private|protocol|public|return|static|struct|switch|throws|true|try|var|while)\b"#
    )
    private static let strings = try? NSRegularExpression(pattern: #""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'"#)
    private static let numbers = try? NSRegularExpression(pattern: #"\b\d+(?:\.\d+)?\b"#)
    private static let tags = try? NSRegularExpression(pattern: #"</?[\w:-]+"#)
    private static let properties = try? NSRegularExpression(pattern: #"[\w-]+(?=\s*:)"#)
    private static let comments = try? NSRegularExpression(pattern: #"^\s*(?://|/\*|\*|<!--).*"#)

    static func highlight(_ line: String, kind: InspectorKind, palette: ChromatikPalette) -> AttributedString {
        var rendered = AttributedString(line)
        guard kind != .text else { return rendered }
        let range = NSRange(line.startIndex..., in: line)
        func apply(_ expression: NSRegularExpression?, _ color: Color) {
            for match in expression?.matches(in: line, range: range) ?? [] {
                guard let matchRange = Range(match.range, in: line),
                      let attrRange = Range(matchRange, in: rendered) else { continue }
                rendered[attrRange].foregroundColor = color
            }
        }
        apply(numbers, palette.highlight)
        switch kind {
        case .html, .xml, .plist: apply(tags, palette.signal)
        case .css: apply(properties, palette.signal)
        default: apply(keywords, palette.signal)
        }
        apply(strings, palette.accent)
        apply(comments, .secondary)
        return rendered
    }
}
