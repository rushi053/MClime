import Foundation
import UniformTypeIdentifiers
import UIKit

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
        guard bytes > 0 else { throw PickedFileError.emptyFile }

        let mime = mimeType(for: dest)
        let prepared = try prepareForUpload(
            at: dest,
            fileName: safeName,
            mimeType: mime,
            byteCount: bytes
        )
        return PickedFile(
            url: dest,
            fileName: prepared.fileName,
            mimeType: prepared.mimeType,
            byteCount: prepared.byteCount
        )
    }

    /// Writes raw `Data` (e.g. an in-memory JPEG from the camera) to
    /// a temp file and returns a `PickedFile`.
    static func writeData(
        _ data: Data,
        fileName: String,
        mimeType: String
    ) throws -> PickedFile {
        guard !data.isEmpty else { throw PickedFileError.emptyFile }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mclime-Uploads", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let dest = tempDir.appendingPathComponent("\(UUID().uuidString)-\(fileName)")
        try data.write(to: dest, options: .atomic)

        let prepared = try prepareForUpload(
            at: dest,
            fileName: fileName,
            mimeType: mimeType,
            byteCount: Int64(data.count)
        )
        return PickedFile(
            url: dest,
            fileName: prepared.fileName,
            mimeType: prepared.mimeType,
            byteCount: prepared.byteCount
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

    // MARK: - Upload normalization
    //
    // The backend allow-lists MIME types and returns 400 for anything
    // it doesn't recognize. iOS camera-roll photos are HEIC by default,
    // and Files picks with no / unknown extensions become
    // `application/octet-stream` — both 400 "sometimes" depending on
    // what the user chose. Normalize here so every picker path sends
    // a name + type the API is likely to accept.

    private struct PreparedPick {
        let fileName: String
        let mimeType: String
        let byteCount: Int64
    }

    private static func prepareForUpload(
        at url: URL,
        fileName: String,
        mimeType: String,
        byteCount: Int64
    ) throws -> PreparedPick {
        var name = sanitizeFileName(fileName)
        var mime = mimeType

        if isHeicFamily(mime: mime, fileName: name) || isHeicFile(at: url) {
            if let converted = convertHeicToJpeg(at: url, fileName: name) {
                name = converted.fileName
                mime = converted.mimeType
                return PreparedPick(
                    fileName: name,
                    mimeType: mime,
                    byteCount: converted.byteCount
                )
            }
        }

        if mime == "application/octet-stream", let sniffed = sniffMime(at: url) {
            mime = sniffed
        }

        return PreparedPick(fileName: name, mimeType: mime, byteCount: byteCount)
    }

    /// Strips path separators and control characters that break
    /// `Content-Disposition` / ASP.NET `IFormFile.FileName`. Keeps
    /// Unicode so names like `étude.pdf` survive.
    static func sanitizeFileName(_ name: String) -> String {
        var s = (name as NSString).lastPathComponent
        let illegal = CharacterSet(charactersIn: "/\\:?*%|\"<>")
            .union(.newlines)
            .union(.illegalCharacters)
            .union(.controlCharacters)
        s = s.components(separatedBy: illegal).joined(separator: "-")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "." || s == ".." {
            s = "upload"
        }
        if s.count > 180 {
            let ext = (s as NSString).pathExtension
            let base = (s as NSString).deletingPathExtension
            let budget = max(8, 180 - ext.count - 1)
            let trimmed = String(base.prefix(budget))
            s = ext.isEmpty ? trimmed : "\(trimmed).\(ext)"
        }
        return s
    }

    private static func isHeicFamily(mime: String, fileName: String) -> Bool {
        let lower = mime.lowercased()
        if lower.contains("heic") || lower.contains("heif") { return true }
        switch (fileName as NSString).pathExtension.lowercased() {
        case "heic", "heif", "hif": return true
        default: return false
        }
    }

    /// ISO-BMFF `ftyp` brand check so we still convert HEIC that was
    /// handed to us as `application/octet-stream` / no extension.
    private static func isHeicFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 16), header.count >= 12 else {
            return false
        }
        let ftyp = header.subdata(in: 4..<8)
        guard String(data: ftyp, encoding: .ascii) == "ftyp" else { return false }
        let brand = String(data: header.subdata(in: 8..<12), encoding: .ascii)?.lowercased() ?? ""
        return ["heic", "heix", "heif", "mif1", "msf1"].contains(brand)
    }

    private static func convertHeicToJpeg(at url: URL, fileName: String) -> PreparedPick? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let image = UIImage(data: data),
              let jpeg = image.jpegData(compressionQuality: 0.85)
        else { return nil }

        do {
            try jpeg.write(to: url, options: .atomic)
        } catch {
            return nil
        }

        let newName = replacingPathExtension(fileName, with: "jpg")
        return PreparedPick(
            fileName: newName,
            mimeType: "image/jpeg",
            byteCount: Int64(jpeg.count)
        )
    }

    private static func replacingPathExtension(_ name: String, with ext: String) -> String {
        let ns = name as NSString
        let base = ns.deletingPathExtension
        if base.isEmpty { return "Photo.\(ext)" }
        return "\(base).\(ext)"
    }

    /// Reads a few header bytes to recover a MIME when the extension
    /// didn't give us one. Office Open XML (docx/xlsx/pptx) is ZIP
    /// on disk — we leave those as octet-stream here and let the
    /// original extension (if any) speak; this is only for truly
    /// extension-less files.
    private static func sniffMime(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 16), header.count >= 4 else {
            return nil
        }
        if header.starts(with: [0x25, 0x50, 0x44, 0x46]) { return "application/pdf" }          // %PDF
        if header.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if header.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if header.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "image/gif" }
        if header.count >= 12,
           header.starts(with: [0x52, 0x49, 0x46, 0x46]),
           header.subdata(in: 8..<12) == Data("WEBP".utf8) {
            return "image/webp"
        }
        return nil
    }
}

enum PickedFileError: LocalizedError {
    case emptyFile

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "That file is empty, so it can't be uploaded."
        }
    }
}
