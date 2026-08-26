import Foundation

// MARK: - RecentSearchStore
//
// On-device persistence for search history. `UserDefaults`-backed so
// the list survives app restarts but is wiped on logout (we clear
// the key from `AuthSession.clear()` — see that file). Capped at 20
// entries: any new entry past that count drops the oldest.
//
// The store is intentionally tiny — no async I/O, no Combine — so
// callers can read/write synchronously without juggling actors.
// Concurrent writes are safe because `UserDefaults` itself is
// thread-safe for `set`/`object(forKey:)`.

@MainActor
final class RecentSearchStore {
    static let shared = RecentSearchStore()

    /// Versioned key — bump the suffix if the schema ever changes so
    /// upgrades don't crash on a stale on-disk shape.
    static let storageKey = "mclime.recent_searches.v1"

    /// Hard ceiling on how many recents we keep locally. Beyond this
    /// the UI starts to feel cluttered and the file size grows
    /// without much value.
    static let maxEntries = 20

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Read

    func load() -> [RecentSearch] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [] }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([RecentSearch].self, from: data)
        } catch {
            // A decode failure usually means a schema drift. Don't
            // crash — drop the value so the next save writes a fresh
            // payload in the current shape.
            #if DEBUG
            print("[RecentSearchStore] Couldn't decode recents — clearing. Error: \(error)")
            #endif
            defaults.removeObject(forKey: Self.storageKey)
            return []
        }
    }

    // MARK: - Write

    /// Inserts (or moves) the given entry to the top of the list and
    /// returns the resulting array. Idempotent on duplicate ids — a
    /// repeat search bubbles the existing entry to the top rather
    /// than creating a duplicate row.
    @discardableResult
    func add(_ entry: RecentSearch) -> [RecentSearch] {
        var list = load()
        list.removeAll { $0.id == entry.id }
        list.insert(entry, at: 0)
        if list.count > Self.maxEntries {
            list = Array(list.prefix(Self.maxEntries))
        }
        save(list)
        return list
    }

    @discardableResult
    func remove(id: String) -> [RecentSearch] {
        var list = load()
        list.removeAll { $0.id == id }
        save(list)
        return list
    }

    func clear() {
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func save(_ list: [RecentSearch]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(list)
            defaults.set(data, forKey: Self.storageKey)
        } catch {
            #if DEBUG
            print("[RecentSearchStore] Couldn't encode recents: \(error)")
            #endif
        }
    }
}
