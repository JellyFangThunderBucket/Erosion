import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChromatikToolsView: View {
    @Environment(\.chromatikAppearance) private var appearance
    @State private var selectedTool: ChromatikTool?

    init(tool: ChromatikTool? = nil) {
        _selectedTool = State(initialValue: tool)
    }

    var body: some View {
        List {
            toolSection("Data", tools: [.json, .propertyList, .base64, .url])
            toolSection("Files", tools: [.checksum, .archive, .image])
            toolSection("Utilities", tools: [.uuid, .color, .regex, .logs])
        }
        .listStyle(.insetGrouped)
        .chromatikWorkspace()
        .navigationTitle("Tools")
        .navigationDestination(item: $selectedTool) { tool in
            ChromatikToolDetail(tool: tool)
                .id(tool)
        }
    }

    private func toolSection(_ title: String, tools: [ChromatikTool]) -> some View {
        Section(title) {
            ForEach(tools) { tool in
                Button {
                    selectedTool = tool
                } label: {
                    HStack {
                        Label(tool.name, systemImage: tool.icon)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.primary)
                    .font(.subheadline.weight(.medium))
                }
                .listRowBackground(appearance.palette.panel)
            }
        }
    }
}

private struct ChromatikToolDetail: View {
    let tool: ChromatikTool

    var body: some View {
        Group {
            switch tool {
            case .json, .base64, .url, .regex: TransformToolView(tool: tool)
            case .propertyList, .checksum, .archive, .image: InspectionToolView(tool: tool)
            case .uuid: UUIDToolView()
            case .color: ColorToolView()
            case .logs: LogView().chromatikWorkspace()
            }
        }
        .navigationTitle(tool.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TransformToolView: View {
    let tool: ChromatikTool
    @State private var input = ""
    @State private var pattern = ""
    @State private var reverse = false
    @State private var output: ChromatikToolOperations.TextResult?
    @State private var exportDocument: ChromatikBinaryExport?
    @State private var showsExport = false
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @State private var busy = false

    var body: some View {
        Form {
            Section("Input") {
                if tool == .regex {
                    TextField("Pattern", text: $pattern)
                        .font(.system(.callout, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                TextEditor(text: $input)
                    .font(.system(.callout, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 144)
                    .accessibilityLabel("Input text")

                if tool == .regex {
                    Toggle("Ignore case", isOn: $reverse)
                } else if tool != .json {
                    Picker("Operation", selection: $reverse) {
                        Text("Encode").tag(false)
                        Text("Decode").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                HStack {
                    if tool == .json {
                        Button("Format JSON") { run(reverse: false) }
                        Spacer()
                        Button("Validate JSON") { run(reverse: true) }
                    } else {
                        Button(actionTitle) { run(reverse: reverse) }
                    }
                }
                .buttonStyle(.borderless)
                .disabled(busy || (input.isEmpty && tool != .regex))
            }

            if busy { ProgressView("Processing…") }
            if let output {
                ToolResultView(text: output.text, label: "Result")
                if let bytes = output.decodedBytes {
                    Button("Save Decoded Bytes", systemImage: "square.and.arrow.down") {
                        exportDocument = ChromatikBinaryExport(data: bytes)
                        showsExport = true
                    }
                }
            }
        }
        .chromatikWorkspace()
        .fileExporter(
            isPresented: $showsExport,
            document: exportDocument,
            contentType: .data,
            defaultFilename: "Decoded.bin"
        ) { response in
            if case let .failure(failure) = response { error = failure.localizedDescription }
            exportDocument = nil
        }
        .onDisappear {
            operation?.cancel()
            busy = false
        }
        .alert("Operation Failed", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var actionTitle: String {
        if tool == .regex { return "Test Expression" }
        return reverse ? "Decode Text" : "Encode Text"
    }

    private func run(reverse: Bool) {
        let selectedTool = tool
        let text = input
        let expression = pattern
        output = nil
        busy = true
        operation?.cancel()
        operation = Task {
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try ChromatikToolOperations.transform(
                        tool: selectedTool, text: text, pattern: expression, reverse: reverse
                    )
                }
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                output = result
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { busy = false }
        }
    }
}

private struct InspectionToolView: View {
    let tool: ChromatikTool
    @State private var url: URL?
    @State private var binaryPlist = false
    @State private var result: ChromatikToolOperations.FileResult?
    @State private var operation: Task<Void, Never>?
    @State private var showsImport = false
    @State private var showsExport = false
    @State private var exportDocument: ChromatikBinaryExport?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        List {
            Section("Source File") {
                Button("Choose File", systemImage: "folder") { showsImport = true }
                if let url {
                    Text(url.lastPathComponent)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                if tool == .propertyList {
                    Picker("Output", selection: $binaryPlist) {
                        Text("XML").tag(false)
                        Text("Binary").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: binaryPlist) {
                        if let url { run(url) }
                    }
                }
            }

            if busy { ProgressView("Reading file…") }
            if let result {
                if let output = result.text {
                    ToolResultView(text: output, label: result.binary != nil ? "Converted Property List" : "Result")
                }
                if let entries = result.entries {
                    Section {
                        if entries.isEmpty {
                            Text("The archive is empty.").foregroundStyle(.secondary)
                        }
                        ForEach(entries) { entry in
                            HStack {
                                Image(systemName: entry.isDirectory ? "folder" : "doc")
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                Text(entry.path).textSelection(.enabled)
                                Spacer()
                                if !entry.isDirectory {
                                    Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption.monospaced())
                        }
                    } header: {
                        Text("\(entries.count.formatted()) Archive Entries")
                    }
                }
                if let bytes = result.binary {
                    Button("Save Property List", systemImage: "square.and.arrow.down") {
                        exportDocument = ChromatikBinaryExport(data: bytes)
                        showsExport = true
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .chromatikWorkspace()
        .fileImporter(isPresented: $showsImport, allowedContentTypes: contentTypes) { selection in
            switch selection {
            case let .success(file):
                url = file
                run(file)
            case let .failure(failure):
                error = failure.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $showsExport,
            document: exportDocument,
            contentType: .propertyList,
            defaultFilename: url?.deletingPathExtension().lastPathComponent ?? "Converted"
        ) { response in
            if case let .failure(failure) = response { error = failure.localizedDescription }
            exportDocument = nil
        }
        .onDisappear {
            operation?.cancel()
            busy = false
        }
        .alert("File Operation Failed", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var contentTypes: [UTType] {
        switch tool {
        case .propertyList: [.propertyList, .xml]
        case .archive: [.zip]
        case .image: [.image]
        default: [.item]
        }
    }

    private func run(_ file: URL) {
        let selectedTool = tool
        let writeBinary = binaryPlist
        busy = true
        result = nil
        operation?.cancel()
        operation = Task {
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try ChromatikToolOperations.inspectFile(file, tool: selectedTool, binaryPlist: writeBinary)
                }
                let value = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                result = value
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { busy = false }
        }
    }
}

private struct UUIDToolView: View {
    @State private var value = UUID().uuidString.lowercased()

    var body: some View {
        List {
            ToolResultView(text: value, label: "UUID")
            Button("Generate UUID", systemImage: "arrow.clockwise") {
                value = UUID().uuidString.lowercased()
            }
        }
        .listStyle(.insetGrouped)
        .chromatikWorkspace()
    }
}

private struct ColorToolView: View {
    @State private var color = Color(red: 0.31, green: 0.73, blue: 0.78)

    var body: some View {
        Form {
            ColorPicker("Color", selection: $color, supportsOpacity: true)
            if let output { ToolResultView(text: output, label: "sRGB") }
        }
        .chromatikWorkspace()
    }

    private var output: String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        let bytes = [red, green, blue, alpha].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let opacityStyle = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
            .precision(.fractionLength(0...3))
        let opacity = opacityStyle.format(Double(alpha))
        return "#\(hex)\nrgba(\(bytes[0]), \(bytes[1]), \(bytes[2]), \(opacity))"
    }
}

private struct ToolResultView: View {
    let text: String
    let label: String

    private var previewEnd: String.Index {
        text.index(text.startIndex, offsetBy: 20_000, limitedBy: text.endIndex) ?? text.endIndex
    }

    var body: some View {
        Section(label) {
            if text.isEmpty {
                Text("Empty output").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    Text(String(text[..<previewEnd]))
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300)
                if previewEnd < text.endIndex {
                    Text("Preview shows the first 20,000 characters.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Copy Full Result", systemImage: "doc.on.doc") {
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true])
                }
            }
        }
    }
}

private struct ChromatikBinaryExport: FileDocument {
    static let readableContentTypes = [UTType.data, UTType.propertyList]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
