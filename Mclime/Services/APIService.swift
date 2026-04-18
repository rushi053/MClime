import Foundation

// MARK: - APIService
// Phase 1: All methods return placeholder data or are no-ops.
// Phase 2: Replace with real network calls to the McLime backend.
//
// Base URL:  https://api.mclime.com/api/v1
// Auth:      X-API-KEY header  (stored in User.apiKey)

final class APIService {
    static let shared = APIService()
    private init() {}

    // TODO: Phase 2 — set base URL from environment config
    private let baseURL = URL(string: "https://api.mclime.com/api/v1")!

    // MARK: - Documents
    // TODO: Phase 2 — GET /documents/metadata?user_id=...
    func fetchDocuments() async throws -> [Document] {
        try await Task.sleep(nanoseconds: 800_000_000)
        return Document.placeholderData
    }

    // TODO: Phase 2 — DELETE /documents/{doc_id}
    func deleteDocument(id: String) async throws {
        try await Task.sleep(nanoseconds: 400_000_000)
    }

    // TODO: Phase 2 — POST /upload-file (multipart/form-data)
    func uploadDocument(name: String, data: Data) async throws -> Document {
        try await Task.sleep(nanoseconds: 1_200_000_000)
        throw AppError.uploadFailed(name) // placeholder — real upload in Phase 2
    }

    // MARK: - Q&A
    // TODO: Phase 2 — POST /qa { question, top_k: 5 }
    func askQuestion(_ question: String) async throws -> String {
        // Simulate realistic API latency (1.2–2s)
        try await Task.sleep(nanoseconds: UInt64.random(in: 1_200_000_000...2_000_000_000))

        // Placeholder responses that demonstrate the conversation flow.
        // Phase 2: replace with real streaming response from /qa endpoint.
        let placeholders = [
            "Based on your uploaded documents, I found relevant information. In Phase 2 this response will be pulled directly from your document corpus using semantic search and RAG.",
            "I searched across your documents for an answer. The full response — including citations and source excerpts — will be available once the /qa API endpoint is connected in Phase 2.",
            "This is a placeholder answer to demonstrate the conversation flow. When integrated with the McLime backend, responses will reference specific passages from your uploaded files.",
            "Great question. After API integration in Phase 2, McLime will analyze your documents and provide a detailed answer with source references from the relevant files."
        ]
        return placeholders.randomElement()!
    }
}
