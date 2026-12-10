import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension View {
    func chromatikFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        asCopy: Bool = true,
        onCompletion: @escaping (Result<[URL], Error>) -> Void
    ) -> some View {
        modifier(ChromatikFileImporter(
            isPresented: isPresented,
            contentTypes: allowedContentTypes,
            allowsMultipleSelection: allowsMultipleSelection,
            asCopy: asCopy,
            onCompletion: onCompletion
        ))
    }

    func chromatikSingleFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        asCopy: Bool = true,
        onCompletion: @escaping (Result<URL, Error>) -> Void
    ) -> some View {
        chromatikFileImporter(
            isPresented: isPresented,
            allowedContentTypes: allowedContentTypes,
            asCopy: asCopy
        ) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first { onCompletion(.success(url)) }
            case let .failure(error):
                onCompletion(.failure(error))
            }
        }
    }
}

private struct ChromatikFileImporter: ViewModifier {
    @Binding var isPresented: Bool
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let asCopy: Bool
    let onCompletion: (Result<[URL], Error>) -> Void
    @State private var pendingResult: Result<[URL], Error>?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: deliverSelection) {
            NativeFilesPicker(
                contentTypes: contentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                asCopy: asCopy
            ) { result in
                pendingResult = result
                isPresented = false
            }
        }
    }

    private func deliverSelection() {
        guard let result = pendingResult else { return }
        pendingResult = nil
        onCompletion(result)
    }
}

private struct NativeFilesPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let asCopy: Bool
    let onFinish: (Result<[URL], Error>?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var onFinish: ((Result<[URL], Error>?) -> Void)?

        init(onFinish: @escaping (Result<[URL], Error>?) -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if urls.isEmpty {
                finish(.failure(PickerError.noSelection))
            } else {
                finish(.success(urls))
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(nil)
        }

        private func finish(_ result: Result<[URL], Error>?) {
            let callback = onFinish
            onFinish = nil
            callback?(result)
        }
    }

    private enum PickerError: LocalizedError {
        case noSelection

        var errorDescription: String? {
            "Files returned an empty selection. Choose the file again."
        }
    }
}
