import Foundation

// MARK: - StorageService

final class StorageService {
    static let shared = StorageService()
    private init() {}

    private let defaults = UserDefaults.standard

    private enum Key {
        static let cachedDocuments = "mclime.cachedDocuments"
    }

    // MARK: - Cache (Phase 2 stubs)

    func cacheDocuments(_ documents: [Document]) { }
    func loadCachedDocuments() -> [Document]? { return nil }

    func clearCache() {
        defaults.removeObject(forKey: Key.cachedDocuments)
    }
}
