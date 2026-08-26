import Foundation

// MARK: - SearchRequest
// `POST /api/search` takes a single-field body.

struct SearchRequest: Encodable {
    let question: String
}

// MARK: - SearchResponseDto
//
// Returned by `POST /api/search` and `GET /api/search/{id}`. Carries
// the answer text, the optional refined query, and the list of
// relevant documents the AI used to compose the answer.
//
// `resultDocuments` is documented as `[...]` without a concrete shape;
// we accept it as a typed array if it parses, and fall back to nil
// otherwise so a future server-side shape change doesn't break us.
//
// The custom decoder accepts a small set of alternate field names —
// `searchLogId` for `id`, `question` for `query`, `answer` for
// `answerText` — because the staging API has been observed to flip
// between the documented and abbreviated shapes between releases.

struct SearchResponseDto: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let userId: String?
    let query: String
    let refinedQuery: String?
    let answerText: String
    let totalDocuments: Int?
    let processingTimeMs: Int?
    let createdAt: Date?
    let resultDocuments: [DocumentMetadataDto]?
    let relevantDocuments: [RelevantDocumentDto]?

    private enum CodingKeys: String, CodingKey {
        case id, searchLogId, searchId
        case userId
        case query, question
        case refinedQuery
        case answerText, answer
        case totalDocuments
        case processingTimeMs
        case createdAt
        case resultDocuments
        case relevantDocuments, sources, documents
    }

    init(
        id: String,
        userId: String?,
        query: String,
        refinedQuery: String?,
        answerText: String,
        totalDocuments: Int?,
        processingTimeMs: Int?,
        createdAt: Date?,
        resultDocuments: [DocumentMetadataDto]?,
        relevantDocuments: [RelevantDocumentDto]?
    ) {
        self.id = id
        self.userId = userId
        self.query = query
        self.refinedQuery = refinedQuery
        self.answerText = answerText
        self.totalDocuments = totalDocuments
        self.processingTimeMs = processingTimeMs
        self.createdAt = createdAt
        self.resultDocuments = resultDocuments
        self.relevantDocuments = relevantDocuments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        // Everything except `id` is decoded leniently: a single field in
        // an unexpected shape (a date in a format we don't recognise, a
        // number sent as a string, one malformed element in the sources
        // array, etc.) must NOT throw away the whole answer. The answer
        // text is what the user came for — secondary metadata degrades
        // to nil/empty instead of failing the entire response.

        // First non-nil string across a set of candidate keys. `try?`
        // already flattens `decodeIfPresent`'s optional, so a single
        // binding is enough; a wrong-typed or null value simply moves on.
        func firstString(_ keys: [CodingKeys]) -> String? {
            for key in keys {
                if let value = try? c.decodeIfPresent(String.self, forKey: key) {
                    return value
                }
            }
            return nil
        }
        // Int that tolerates being sent as a JSON number, double, or string.
        func lenientInt(_ key: CodingKeys) -> Int? {
            if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i }
            if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return Int(d) }
            if let s = try? c.decodeIfPresent(String.self, forKey: key), let parsed = Int(s) {
                return parsed
            }
            return nil
        }
        // Array that drops any element that fails to decode instead of
        // failing the whole array (and therefore the whole response).
        func lenientArray<T: Decodable>(_ type: T.Type, keys: [CodingKeys]) -> [T]? {
            for key in keys {
                if let wrapped = try? c.decodeIfPresent([LenientElement<T>].self, forKey: key) {
                    return wrapped.compactMap(\.value)
                }
            }
            return nil
        }

        guard let resolvedId = firstString([.id, .searchLogId, .searchId]),
              !resolvedId.isEmpty else {
            throw DecodingError.keyNotFound(
                CodingKeys.id,
                .init(
                    codingPath: c.codingPath,
                    debugDescription: "Missing id/searchLogId/searchId."
                )
            )
        }
        self.id = resolvedId

        self.userId = firstString([.userId])
        self.query = firstString([.query, .question]) ?? ""
        self.refinedQuery = firstString([.refinedQuery])
        self.answerText = firstString([.answerText, .answer]) ?? ""
        self.totalDocuments = lenientInt(.totalDocuments)
        self.processingTimeMs = lenientInt(.processingTimeMs)
        self.createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        self.resultDocuments = lenientArray(DocumentMetadataDto.self, keys: [.resultDocuments])
        self.relevantDocuments = lenientArray(
            RelevantDocumentDto.self,
            keys: [.relevantDocuments, .sources, .documents]
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(userId, forKey: .userId)
        try c.encode(query, forKey: .query)
        try c.encodeIfPresent(refinedQuery, forKey: .refinedQuery)
        try c.encode(answerText, forKey: .answerText)
        try c.encodeIfPresent(totalDocuments, forKey: .totalDocuments)
        try c.encodeIfPresent(processingTimeMs, forKey: .processingTimeMs)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(resultDocuments, forKey: .resultDocuments)
        try c.encodeIfPresent(relevantDocuments, forKey: .relevantDocuments)
    }
}

// MARK: - LenientElement
//
// Decodes `T` if it can, otherwise captures `nil` instead of throwing.
// Used to decode arrays where one malformed element shouldn't discard
// the entire array (and, for search, the entire answer).

private struct LenientElement<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.value = try? container.decode(T.self)
    }
}

// MARK: - RelevantDocumentDto
//
// Lighter projection of `DocumentMetadataDto` returned alongside an
// answer. Same fields, but the API doc lists fewer of them — we model
// just the documented set, with optionals on anything that might be
// missing.

struct RelevantDocumentDto: Codable, Sendable, Equatable, Identifiable {
    let documentId: String
    let title: String?
    let originalFileName: String?
    let contentType: String?
    let fileSize: Int64?
    let uploadedAt: Date?
    let isStarred: Bool?
    let thumbnailUrl: String?
    let categories: String?

    /// `Identifiable` conformance — `documentId` is the canonical id.
    var id: String { documentId }

    /// Best-effort display name: prefer `title`, fall back to filename,
    /// finally to a generic placeholder.
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let originalFileName, !originalFileName.isEmpty { return originalFileName }
        return "Untitled document"
    }
}

// MARK: - SearchFeedbackRequest
//
// `POST /api/search/{id}/feedback` — `searchLogId` must equal the path
// `id` per the API doc. `rating` is a Swift Int (the API expects a
// short, but JSON has no such distinction).

struct SearchFeedbackRequest: Encodable {
    let searchLogId: String
    let rating: Int   // 1 = thumbs up, -1 = thumbs down
    let comment: String?
}
