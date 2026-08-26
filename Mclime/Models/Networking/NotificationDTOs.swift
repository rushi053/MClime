import Foundation

// MARK: - NotificationDto
//
// Mirrors the server's notification payload. `metadata` is a free-form
// JSON object on the server (e.g. `{ "documentId": "uuid" }`); we
// expose it as a typed `[String: AnyJSONValue]` so call sites can dig
// into specific keys without losing type safety.

struct NotificationDto: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let userId: String?
    let type: String
    let title: String?
    let message: String?
    let isRead: Bool
    let createdAt: Date?
    let readAt: Date?
    let metadata: [String: AnyJSONValue]?

    /// Pulls a `documentId` out of the metadata bag if present. Most
    /// document-related notifications include this so the UI can
    /// deep-link into the file.
    var documentId: String? {
        metadata?["documentId"]?.stringValue
            ?? metadata?["DocumentId"]?.stringValue
    }

    var folderId: String? {
        metadata?["folderId"]?.stringValue
            ?? metadata?["FolderId"]?.stringValue
    }
}

// MARK: - NotificationDto Codable
//
// The server (see API docs §9) sends notifications as
// `{ subject, body, channel, sent, sentAt, ... }` — NOT the
// `title`/`message` shape the memberwise model uses. We map
// `subject → title` and `body → message` on decode, while still
// accepting `title`/`message` in case a deployment sends those.
// Everything is decoded leniently so one odd field never drops a
// whole notification. Declared in an extension so the synthesized
// memberwise initializer stays available to the view models.

extension NotificationDto {
    private enum CodingKeys: String, CodingKey {
        case id, userId, type
        case title, subject
        case message, body
        case isRead, createdAt, readAt, metadata
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let intId: Int? = try? c.decode(Int.self, forKey: .id)
        self.id = (try? c.decode(String.self, forKey: .id))
            ?? intId.map { String($0) }
            ?? UUID().uuidString
        self.userId = try? c.decodeIfPresent(String.self, forKey: .userId) ?? nil
        self.type = (try? c.decodeIfPresent(String.self, forKey: .type) ?? nil) ?? ""
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title) ?? nil)
            ?? (try? c.decodeIfPresent(String.self, forKey: .subject) ?? nil)
        self.message = (try? c.decodeIfPresent(String.self, forKey: .message) ?? nil)
            ?? (try? c.decodeIfPresent(String.self, forKey: .body) ?? nil)
        self.isRead = (try? c.decodeIfPresent(Bool.self, forKey: .isRead) ?? nil) ?? false
        self.createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt) ?? nil
        self.readAt = try? c.decodeIfPresent(Date.self, forKey: .readAt) ?? nil
        self.metadata = try? c.decodeIfPresent([String: AnyJSONValue].self, forKey: .metadata) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(userId, forKey: .userId)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(message, forKey: .message)
        try c.encode(isRead, forKey: .isRead)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(readAt, forKey: .readAt)
        try c.encodeIfPresent(metadata, forKey: .metadata)
    }
}

// MARK: - UnreadCountResponse
//
// `GET /api/notifications/unread-count` is documented to return
// `{ "unreadCount": Int }`, but the staging deployment has been
// observed to send `{ "count": Int }` instead. We accept either key
// so the badge keeps working regardless of which shape the server
// is on, and additionally accept a bare integer body
// (`{"count":0}` is 11 bytes; some endpoints return just `0`).

struct UnreadCountResponse: Codable, Sendable, Equatable {
    let unreadCount: Int

    private enum CodingKeys: String, CodingKey {
        case unreadCount
        case count
        case unread_count
        case Count
        case unread
    }

    init(unreadCount: Int) {
        self.unreadCount = unreadCount
    }

    init(from decoder: Decoder) throws {
        // Object form — try the documented key first, then the
        // alternates we've seen in the wild. `try?` on each key so a
        // present-but-wrong-type value moves on to the next candidate
        // instead of failing the whole decode.
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            for key in [CodingKeys.unreadCount, .count, .unread_count, .Count, .unread] {
                if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
                    self.unreadCount = value
                    return
                }
            }
            throw DecodingError.dataCorruptedError(
                forKey: CodingKeys.unreadCount,
                in: container,
                debugDescription: "Expected one of unreadCount/count/unread_count/unread keys."
            )
        }
        // Bare integer fallback — `42`, `0`, etc.
        let single = try decoder.singleValueContainer()
        self.unreadCount = try single.decode(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(unreadCount, forKey: .unreadCount)
    }
}

// MARK: - AnyJSONValue
//
// Tiny existential wrapper so we can decode arbitrary JSON values out
// of the `metadata` bag. The server uses this for flexible
// per-notification context (`documentId`, action urls, etc.); the
// shape can evolve without forcing us to ship a new app build.

enum AnyJSONValue: Codable, Sendable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([AnyJSONValue])
    case object([String: AnyJSONValue])

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return String(b)
        default: return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([AnyJSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: AnyJSONValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }
}
