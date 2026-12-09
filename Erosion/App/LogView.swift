//
//  LogView.swift
//  dirtyZero
//
//  Created by lunginspector on 4/17/26.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LogView: View {
    @Environment(\.chromatikAppearance) private var appearance
    @ObservedObject private var store = ChromatikLogStore.shared
    @State private var query = ""
    @State private var severity: ChromatikLogSeverity?
    @State private var exportDocument: ChromatikTextExport?
    @State private var showsExport = false
    @State private var error: String?
    @State private var expanded: Set<UUID> = []

    private var results: [ChromatikLogEntry] {
        store.entries.filter { entry in
            (severity == nil || severity == entry.severity) &&
                (query.isEmpty || entry.message.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            if results.isEmpty {
                ContentUnavailableView(
                    store.entries.isEmpty ? "No Diagnostics" : "No Matching Diagnostics",
                    systemImage: "terminal"
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(results.reversed()) { entry in
                            row(entry)
                            Divider()
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .fileExporter(
            isPresented: $showsExport,
            document: exportDocument,
            contentType: .plainText,
            defaultFilename: "CHROMATIK Diagnostics"
        ) { result in
            if case let .failure(failure) = result { error = failure.localizedDescription }
            exportDocument = nil
        }
        .alert("Export Failed", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Find diagnostics", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("Search diagnostics")
            Menu {
                Picker("Severity", selection: $severity) {
                    Text("All severities").tag(ChromatikLogSeverity?.none)
                    ForEach(ChromatikLogSeverity.allCases) { value in
                        Text(value.rawValue).tag(Optional(value))
                    }
                }
            } label: {
                Label(severity?.rawValue ?? "All severities", systemImage: "line.3.horizontal.decrease.circle")
                    .labelStyle(.iconOnly)
                    .symbolVariant(severity == nil ? .none : .fill)
            }

            Menu {
                Button("Copy Filtered Diagnostics", systemImage: "doc.on.doc") {
                    copy(exportText)
                }
                Button("Save Filtered Diagnostics", systemImage: "square.and.arrow.down") {
                    exportDocument = ChromatikTextExport(text: exportText)
                    showsExport = true
                }
            } label: {
                Label("Log actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .disabled(results.isEmpty)
        }
        .padding()
    }

    private func row(_ entry: ChromatikLogEntry) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { expanded.contains(entry.id) },
            set: { isExpanded in
                if isExpanded { expanded.insert(entry.id) } else { expanded.remove(entry.id) }
            }
        )) {
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.timestamp.formatted(date: .abbreviated, time: .complete))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(entry.message).textSelection(.enabled)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(entry.severity.rawValue.uppercased())
                        .foregroundStyle(color(for: entry.severity))
                    Text(entry.timestamp, format: .dateTime.hour().minute().second())
                        .foregroundStyle(.secondary)
                }
                .fontWeight(.semibold)
                Text(entry.message).lineLimit(1)
                    .foregroundStyle(.primary)
            }
            .padding(.vertical, 8)
        }
        .font(.system(.caption, design: .monospaced))
        .contextMenu {
            Button("Copy Entry", systemImage: "doc.on.doc") { copy(entry.message) }
        }
    }

    private var exportText: String {
        results.map { "\($0.timestamp.ISO8601Format()) [\($0.severity.rawValue)] \($0.message)" }
            .joined(separator: "\n")
    }

    private func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
        )
    }

    private func color(for severity: ChromatikLogSeverity) -> Color {
        switch severity {
        case .debug: .secondary
        case .info: appearance.palette.accent
        case .warning: appearance.palette.highlight
        case .error: appearance.palette.signal
        }
    }
}

struct ChromatikTextExport: FileDocument {
    static let readableContentTypes = [UTType.plainText]
    let text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
              let text = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
