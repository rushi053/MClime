import Foundation
import UniformTypeIdentifiers

// MARK: - PickedFile
//
// What every picker (UIDocumentPicker, PhotosPicker, UIImagePickerController)
// hands back to the upload sheet. We always copy the source file to a
// process-owned temp directory before producing this so callers don't
// have to juggle security-scoped URLs or PhotosKit's short-lived
// temporary files. The temp file lives under
// `FileManager.default.temporaryDirectory` and is cleaned up by the
// coordinator after the upload completes (or fails).

struct PickedFile: Sendable, Identifiable {
    let id: UUID = UUID()
    let url: URL
    let fileName: String
    let mimeType: String
    let byteCount: Int64

    /// Drops the temp file. Called after the upload terminates so we
    /// don't keep large files on disk indefinitely. Errors are
    /// swallowed — best-effort cleanup.
    func cleanup() {
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - PickedFile factory helpers

enum PickedFileFactory {
    /// Copies `sourceURL` to a temp file we own and wraps it in a
    /// `PickedFile`. Handles security-scoped URLs (returned by
    /// `UIDocumentPickerViewController`) by entering the access scope
    /// for the duration of the copy.
    static func copyToTemp(
        sourceURL: URL,
        accessSecurityScoped: Bool = false
    ) throws -> PickedFile {
        let scoped = accessSecurityScoped && sourceURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mclime-Uploads", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fileName = sourceURL.lastPathComponent
        let safeName = fileName.isEmpty ? "Upload-\(UUID().uuidString)" : fileName

        // Prefix with a UUID so duplicate filenames don't collide
        // between uploads in the same temp dir.
        let dest = tempDir.appendingPathComponent("\(UUID().uuidString)-\(safeName)")
        try FileManager.default.copyItem(at: sourceURL, to: dest)

        let attrs = try dest.resourceValues(forKeys: [.fileSizeKey])
        let bytes = Int64(attrs.fileSize ?? 0)

        let mime = mimeType(for: dest)

        return PickedFile(
            url: dest,
            fileName: safeName,
            mimeType: mime,
            byteCount: bytes
        )
    }

    /// Writes raw `Data` (e.g. an in-memory JPEG from the camera) to
    /// a temp file and returns a `PickedFile`.
    static func writeData(
        _ data: Data,
        fileName: String,
        mimeType: String
    ) throws -> PickedFile {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mclime-Uploads", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let dest = tempDir.appendingPathComponent("\(UUID().uuidString)-\(fileName)")
        try data.write(to: dest, options: .atomic)

        return PickedFile(
            url: dest,
            fileName: fileName,
            mimeType: mimeType,
            byteCount: Int64(data.count)
        )
    }

    /// Best-effort MIME inference from a URL's file extension. Falls
    /// back to `application/octet-stream` for unknown types.
    static func mimeType(for url: URL) -> String {
        let ext = url.pathExtension
        guard !ext.isEmpty else { return "application/octet-stream" }
        if let utType = UTType(filenameExtension: ext),
           let mime = utType.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }
}
