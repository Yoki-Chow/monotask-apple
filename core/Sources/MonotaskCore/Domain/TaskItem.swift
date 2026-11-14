import GRDB

/// keep = 不动该列；set = 写入，可空列用 Field<String?> 等，.set(nil) 为显式清空。
public enum Field<T> {
    case keep
    case set(T)
}

public struct TaskItem: Codable, Equatable, Identifiable, Sendable, FetchableRecord {
    public var id: String
    public var kind: Kind
    public var title: String
    public var note: String?
    public var parentID: String?
    public var status: Status
    public var scheduledAt: Int?
    public var estimatedMinutes: Int?
    public var recurrenceDays: Int?
    public var trashedAt: Int?
    public var ekEventIdentifier: String?
    public var hlc: String
    public var updatedAt: Int

    public init(id: String, kind: Kind, title: String, note: String? = nil, parentID: String? = nil,
                status: Status, scheduledAt: Int? = nil, estimatedMinutes: Int? = nil,
                recurrenceDays: Int? = nil, trashedAt: Int? = nil, ekEventIdentifier: String? = nil,
                hlc: String, updatedAt: Int) {
        self.id = id
        self.kind = kind
        self.title = title
        self.note = note
        self.parentID = parentID
        self.status = status
        self.scheduledAt = scheduledAt
        self.estimatedMinutes = estimatedMinutes
        self.recurrenceDays = recurrenceDays
        self.trashedAt = trashedAt
        self.ekEventIdentifier = ekEventIdentifier
        self.hlc = hlc
        self.updatedAt = updatedAt
    }
}

/// 标签独立实体（contracts/schema.md tag 实体与挂载）：组也是标签（isGroup = true），deleted 为 tombstone。
public struct Tag: Codable, Equatable, Sendable, FetchableRecord {
    public var id: String
    public var name: String
    public var parentID: String?
    public var isGroup: Bool
    public var deleted: Bool
    public var hlc: String
    public var updatedAt: Int
}

struct ItemTag: Equatable {
    var itemID: String
    var tagID: String
    var hlc: String
    var updatedAt: Int
}
