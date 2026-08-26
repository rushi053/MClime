import SwiftUI
import UniformTypeIdentifiers

// MARK: - DocumentPickerView
//
// Thin SwiftUI wrapper around `UIDocumentPickerViewController` so the
// upload sheet can let users pick a file from Files / iCloud / a
// connected provider. The picker copies the chosen file out of the
// security-scoped sandbox into our temp dir (via `PickedFileFactory`)
// before invoking `onPick`, so the caller never has to think about
// `startAccessingSecurityScopedResource()`.
//
// `SwiftUI.fileImporter` exists and is simpler, but it doesn't yet
// support multi-file selection cleanly across iOS versions and gives
// us less control over Cancel handling — the imperative wrapper lets
// us guarantee the sheet always reports completion.

struct DocumentPickerView: UIViewControllerRepresentable {
    /// Allowed UTI types — typically PDFs, images, office docs.
    /// Leaving this default to `[.item]` matches "everything".
    var contentTypes: [UTType] = [.item]
    var allowsMultipleSelection: Bool = false
    var onPick: ([PickedFile]) -> Void
    var onError: (Error) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: true   // request a usable copy; we still copy
                           // again to tag it with our naming scheme
                           // and centralise cleanup
        )
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        // Static configuration — no live updates.
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPickerView

        init(parent: DocumentPickerView) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            var picked: [PickedFile] = []
            for url in urls {
                do {
                    // `asCopy: true` already gives us a non-scoped
                    // file, but we still copy to our own temp dir so
                    // the lifecycle is centralised.
                    let file = try PickedFileFactory.copyToTemp(
                        sourceURL: url,
                        accessSecurityScoped: false
                    )
                    picked.append(file)
                } catch {
                    parent.onError(error)
                    return
                }
            }
            parent.onPick(picked)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onPick([])
        }
    }
}
