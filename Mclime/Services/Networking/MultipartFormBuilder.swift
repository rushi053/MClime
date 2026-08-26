import Foundation

// MARK: - MultipartFormBuilder
//
// Builds an HTTP `multipart/form-data` body. The shape is:
//
//   --<boundary>\r\n
//   Content-Disposition: form-data; name="<fieldName>"; filename="<file>"\r\n
//   Content-Type: <mime>\r\n
//   \r\n
//   <binary>\r\n
//   --<boundary>\r\n
//   Content-Disposition: form-data; name="<otherField>"\r\n
//   \r\n
//   <value>\r\n
//   --<boundary>--\r\n
//
// We assemble the bytes into `Data` once because the document upload
// endpoint is only used for files ≤ 50 MB; anything larger goes
// through the multipart-S3 flow which streams chunks. Writing 50 MB
// to memory is fine on iOS — modern devices have far more RAM and
// the alternative (a streamed `InputStream`-backed `URLRequest`) is
// considerably more code for minimal gain.

struct MultipartFormBuilder {
    /// `boundary` is included in the `Content-Type` header so the
    /// server can split the body on it. Must not appear in any of
    /// the part contents — UUIDs guarantee that.
    let boundary: String

    init(boundary: String = "Boundary-" + UUID().uuidString) {
        self.boundary = boundary
    }

    /// `multipart/form-data; boundary=<boundary>` — set this as the
    /// request's `Content-Type` header.
    var contentType: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    /// Builds the request body for a single binary file part plus
    /// optional text fields. The text fields are emitted *before* the
    /// file part, which matches the convention every server we've
    /// seen prefers.
    ///
    /// - Parameters:
    ///   - fileFieldName: name of the binary form field (typically `file`)
    ///   - fileData: raw bytes
    ///   - fileName: filename to send in the Content-Disposition header
    ///   - mimeType: e.g. `application/pdf`. Default falls back to
    ///     `application/octet-stream` for unknown types.
    ///   - textFields: ordered key/value pairs sent before the file
    ///     part. Use a `KeyValuePairs` so call sites can keep declaration
    ///     order without sorting.
    func buildBody(
        fileFieldName: String = "file",
        fileData: Data,
        fileName: String,
        mimeType: String = "application/octet-stream",
        textFields: KeyValuePairs<String, String> = [:]
    ) -> Data {
        var body = Data()
        let crlf = "\r\n"

        for (name, value) in textFields {
            body.appendString("--\(boundary)\(crlf)")
            body.appendString("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)")
            body.appendString("\(value)\(crlf)")
        }

        body.appendString("--\(boundary)\(crlf)")
        body.appendString(
            "Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(escape(fileName))\"\(crlf)"
        )
        body.appendString("Content-Type: \(mimeType)\(crlf)\(crlf)")
        body.append(fileData)
        body.appendString(crlf)

        body.appendString("--\(boundary)--\(crlf)")
        return body
    }

    /// Variant of `buildBody` that takes ordered `[(name, value)]`
    /// pairs instead of `KeyValuePairs`. Useful when the field set
    /// is decided dynamically (e.g. only emit `clearProfilePicture`
    /// when the user opted in).
    func buildBody(
        fileFieldName: String,
        fileData: Data,
        fileName: String,
        mimeType: String,
        textFields: [(String, String)]
    ) -> Data {
        var body = Data()
        let crlf = "\r\n"

        for (name, value) in textFields {
            body.appendString("--\(boundary)\(crlf)")
            body.appendString("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)")
            body.appendString("\(value)\(crlf)")
        }

        body.appendString("--\(boundary)\(crlf)")
        body.appendString(
            "Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(escape(fileName))\"\(crlf)"
        )
        body.appendString("Content-Type: \(mimeType)\(crlf)\(crlf)")
        body.append(fileData)
        body.appendString(crlf)

        body.appendString("--\(boundary)--\(crlf)")
        return body
    }

    /// Builds a body with only text fields (no file). Used by endpoints
    /// like `PUT /api/profile` where the photo is optional.
    func buildBody(textFields: [(String, String)]) -> Data {
        var body = Data()
        let crlf = "\r\n"

        for (name, value) in textFields {
            body.appendString("--\(boundary)\(crlf)")
            body.appendString("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)")
            body.appendString("\(value)\(crlf)")
        }
        body.appendString("--\(boundary)--\(crlf)")
        return body
    }

    /// Escapes any `"` in a filename so a malicious or weird filename
    /// can't break the Content-Disposition header. RFC 7578 says
    /// servers should accept either percent-encoding or backslash
    /// escaping; backslash is more interoperable.
    private func escape(_ filename: String) -> String {
        filename.replacingOccurrences(of: "\"", with: "\\\"")
    }
}

// MARK: - Data + appendString helper

private extension Data {
    mutating func appendString(_ string: String) {
        if let data = string.data(using: .utf8) {
            append(data)
        }
    }
}
