import Foundation

// MARK: - SearchResult
// Represents a document match returned by the /search endpoint.
// Used in Phase 2 for document browsing and search-within-drive features.

struct SearchResult: Identifiable, Equatable {
    let id: String
    let document: Document
    /// Semantic relevance score 0.0–1.0 (from Phase 2 API)
    let relevanceScore: Double
    /// The matching text excerpt, truncated for display
    let excerpt: String

    var truncatedExcerpt: String {
        excerpt.count > 50 ? String(excerpt.prefix(50)) + "..." : excerpt
    }
}
