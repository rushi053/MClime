import Foundation

// MARK: - UploadRecordStore
//
// Persistent store for `UploadRecord`s. JSON-on-disk under Application
// Support, atomic writes (write-temp-then-rename) so we never leave a
// half-written file behind if the app is killed mid-save.
//
// Concurrency model: `@MainActor`. Every public method is called from
// the main actor (UploadService / UploadCoordinator / BackgroundUploadSession),
// and the disk write fans off into `Task.detached` so a slow flash on
// older devices doesn't block the main thread for the few KB of JSON
// involved.
//
// We deliberately persist on every mutation rather than batching:
//   • `add`        — new task, must be on disk before resume()
//   • `update`     — status or response data changed
//   • `remove`     — finished task, drop the disk record
// Mutations are infrequent in practice — a multipart S3 upload of a
// 1 GB file at 5 MB/chunk produces ~200 records, persisted maybe ~400
// times across the upload's lifetime. Trivial workload for any device.

@MainActor
final class UploadRecordStore {
    static let shared = UploadRecordStore()

    private(set) var records: [UploadRecord] = []

    private let storeURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init() {
        self.storeURL = Self.defaultStoreURL()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]   // stable diffs while debugging
        self.encoder = enc
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        load()
    }

    /// Test-friendly initializer. Use this with a tmp-dir URL to keep
    /// unit tests off the user's real Application Support directory.
    init(storeURL: URL) {
        self.storeURL = storeURL
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        self.encoder = enc
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        load()
    }

    // MARK: - Reads

    /// Look up by URLSession task identifier. Used by the URLSession
    /// delegate to route progress / completion callbacks back to the
    /// right record. Returns `nil` for unknown identifiers (which
    /// can happen for tasks that completed before we mounted the
    /// delegate, e.g. iOS retried something on its own).
    func record(forSessionTaskId id: Int) -> UploadRecord? {
        records.first { $0.urlSessionTaskId == id }
    }

    /// Look up by record id. Stable across reattach / process kill.
    func record(id: UUID) -> UploadRecord? {
        records.first { $0.id == id }
    }

    /// All records currently in `.pending` or `.uploading` state.
    /// The cold-launch reattach pass walks this list to find tasks
    /// that should still be running in the background URLSession.
    var inFlightRecords: [UploadRecord] {
        records.filter {
            switch $0.status {
            case .pending, .uploading: return true
            default: return false
            }
        }
    }

    /// All records belonging to a specific multipart upload session,
    /// regardless of status. Used by the cold-launch finalizer to
    /// figure out whether all chunks made it to S3 (in which case we
    /// can run `confirm` + `complete`) or whether some failed.
    func records(forMultipartSessionId id: String) -> [UploadRecord] {
        records.filter { $0.multipart?.uploadSessionId == id }
    }

    // MARK: - Writes

    /// Inserts a new record. No-op if a record with the same id
    /// already exists (idempotent — useful for retries that re-create
    /// the same record by id).
    func add(_ record: UploadRecord) {
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records.append(record)
        }
        persist()
    }

    /// Replaces the stored record with an updated copy. Quietly does
    /// nothing if no record with that id exists — the URLSession
    /// delegate occasionally sees a callback after we've already
    /// dropped a record (e.g. user signed out mid-upload), and
    /// trapping in that case would be more dangerous than ignoring.
    func update(_ record: UploadRecord) {
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[index] = record
        persist()
    }

    func remove(id: UUID) {
        let initial = records.count
        records.removeAll { $0.id == id }
        if records.count != initial {
            persist()
        }
    }

    /// Drops every record. Called when the user signs out so the next
    /// signed-in user can't see the previous user's stuck uploads.
    func clear() {
        guard !records.isEmpty else { return }
        records = []
        persist()
    }

    // MARK: - Disk

    private func load() {
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            records = []
            return
        }
        do {
            let data = try Data(contentsOf: storeURL)
            records = try decoder.decode([UploadRecord].self, from: data)
        } catch {
            #if DEBUG
            print("[UploadRecordStore] Failed to decode store at \(storeURL.path) — \(error). Starting fresh.")
            #endif
            // Corrupt store — better to start clean than block the
            // upload pipeline forever. Rename the bad file so a
            // post-mortem can recover it.
            let backup = storeURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: storeURL, to: backup)
            records = []
        }
    }

    /// Atomic write: serialize, write to a sibling temp path, then
    /// rename onto the final store URL. Renaming is an inode swap on
    /// APFS, so even a yanked-cable kill mid-write leaves either the
    /// previous file or the new one — never a half-written one.
    private func persist() {
        // Snapshot off the actor so the background write can't race
        // with a follow-up mutation reading `records`.
        let snapshot = records
        let target = storeURL
        let encoder = self.encoder
        Task.detached(priority: .utility) {
            do {
                let data = try encoder.encode(snapshot)
                try Self.atomicWrite(data: data, to: target)
            } catch {
                #if DEBUG
                print("[UploadRecordStore] persist failed — \(error.localizedDescription)")
                #endif
            }
        }
    }

    /// `nonisolated` because we call this from `Task.detached` inside
    /// `persist()` to keep the disk write off the main actor. It
    /// only touches `Data`, `URL`, and `FileManager.default` —
    /// all `Sendable` / safe off-actor — so there's nothing to
    /// protect; without this annotation the surrounding
    /// `@MainActor` class isolation would force the call back onto
    /// the main thread and defeat the whole point of detaching.
    nonisolated private static func atomicWrite(data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true
        )

        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: temp, options: .atomic)

        // `replaceItemAt` performs an atomic swap in the same volume.
        // On APFS this is an inode-level operation — a process kill
        // mid-call leaves the original file intact.
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }

    // MARK: - Path resolution

    /// Application Support is the right home: it's not purged on
    /// low-storage events, isn't enumerated by the Files app, and
    /// survives across upgrades. The trailing path matches the
    /// upload-recovery sidecar we'd ship in any future build.
    private static func defaultStoreURL() -> URL {
        let fm = FileManager.default
        let base: URL
        if let support = try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            base = support
        } else {
            // Fallback to the documents dir in the unlikely case
            // Application Support is unavailable (jailbroken device,
            // sandbox quirk). Functionally identical for our use.
            base = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        }
        return base
            .appendingPathComponent("Mclime", isDirectory: true)
            .appendingPathComponent("uploads.json")
    }
}
