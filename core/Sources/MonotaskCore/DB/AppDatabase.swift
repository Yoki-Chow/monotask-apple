import Foundation
import GRDB

public final class AppDatabase {
    public static let wallClockMillis: () -> Int = { Int(Date().timeIntervalSince1970 * 1000) }

    let dbQueue: DatabaseQueue
    let hlcClock: HlcClock
    public private(set) var deviceId: String

    /// path 传 nil 建内存库；传文件路径建文件库，父目录不存在则先创建。
    public init(path: String?) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue: DatabaseQueue
        if let path {
            let directory = (path as NSString).deletingLastPathComponent
            if !directory.isEmpty {
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            }
            queue = try DatabaseQueue(path: path, configuration: configuration)
        } else {
            queue = try DatabaseQueue(configuration: configuration)
        }
        try Schema.migrator.migrate(queue)
        let storedDeviceId = try queue.write { db in
            if let existing = try String.fetchOne(db, sql: "SELECT \"value\" FROM \"local_meta\" WHERE \"key\" = 'deviceId'") {
                return existing
            }
            let generated = UUID().uuidString.lowercased()
            try db.execute(
                sql: "INSERT OR IGNORE INTO \"local_meta\" (\"key\", \"value\") VALUES ('deviceId', ?)",
                arguments: [generated])
            return generated
        }
        dbQueue = queue
        deviceId = storedDeviceId
        hlcClock = HlcClock(nodeId: String(storedDeviceId.replacingOccurrences(of: "-", with: "").prefix(8)))
    }

    public static func live() throws -> AppDatabase {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("monotask", isDirectory: true)
        return try AppDatabase(path: directory.appendingPathComponent("db.sqlite").path)
    }

    /// 一切行变更必打新 hlc + updatedAt，契约依据 contracts/schema.md（改数据必打 hlc）。
    private func stamp() throws -> (hlc: String, updatedAt: Int) {
        (try hlcClock.tick().value, Self.wallClockMillis())
    }

    public func capture(title: String, note: String? = nil) throws -> TaskItem {
        let id = UUID().uuidString.lowercased()
        try dbQueue.write { db in
            let stamp = try self.stamp()
            try db.execute(
                sql: """
                INSERT INTO "task_items" ("id", "kind", "title", "note", "status", "hlc", "updatedAt")
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [id, Kind.inbox, title, note, Status.inbox, stamp.hlc, stamp.updatedAt])
        }
        return try reload(id)
    }

    /// 通用建条工厂：status 恒为 active，kind/status 后续变更一律走 TransitionService。
    public func createItem(kind: Kind, title: String, note: String? = nil, parentID: String? = nil,
                           scheduledAt: Int? = nil, estimatedMinutes: Int? = nil, recurrenceDays: Int? = nil) throws -> TaskItem {
        let id = UUID().uuidString.lowercased()
        try dbQueue.write { db in
            let stamp = try self.stamp()
            try db.execute(
                sql: """
                INSERT INTO "task_items" ("id", "kind", "title", "note", "parentID", "status", "scheduledAt", "estimatedMinutes", "recurrenceDays", "hlc", "updatedAt")
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [id, kind, title, note, parentID, Status.active, scheduledAt,
                            estimatedMinutes, recurrenceDays, stamp.hlc, stamp.updatedAt])
        }
        return try reload(id)
    }

    public func editFields(_ id: String, title: Field<String> = .keep, note: Field<String?> = .keep,
                           scheduledAt: Field<Int?> = .keep, estimatedMinutes: Field<Int?> = .keep,
                           recurrenceDays: Field<Int?> = .keep) throws -> TaskItem {
        try dbQueue.write { db in
            let stamp = try self.stamp()
            var assignments: [(String, DatabaseValue)] = []
            if case .set(let value) = title { assignments.append(("title", value.databaseValue)) }
            if case .set(let value) = note { assignments.append(("note", value.databaseValue)) }
            if case .set(let value) = scheduledAt { assignments.append(("scheduledAt", value.databaseValue)) }
            if case .set(let value) = estimatedMinutes { assignments.append(("estimatedMinutes", value.databaseValue)) }
            if case .set(let value) = recurrenceDays { assignments.append(("recurrenceDays", value.databaseValue)) }
            assignments.append(("hlc", stamp.hlc.databaseValue))
            assignments.append(("updatedAt", stamp.updatedAt.databaseValue))
            var arguments = assignments.map(\.1)
            arguments.append(id.databaseValue)
            let sql = "UPDATE \"task_items\" SET "
                + assignments.map { "\"\($0.0)\" = ?" }.joined(separator: ", ")
                + " WHERE \"id\" = ?"
            try db.execute(sql: sql, arguments: StatementArguments(arguments))
        }
        return try reload(id)
    }

    // —— local_meta KV 原语（settings.md 全部持久化经此落库，对齐 Flutter metaGet/metaSet）——

    public func metaGet(_ key: String) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT \"value\" FROM \"local_meta\" WHERE \"key\" = ?", arguments: [key])
        }
    }

    public func metaSet(_ key: String, _ value: String) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO \"local_meta\" (\"key\", \"value\") VALUES (?, ?)",
                arguments: [key, value])
        }
    }

    /// cycleDays <= 0 = 永不清理；到期判断沿 Flutter 语义为严格小于 cutoff。
    /// 同步门控（contracts/schema.md 物理删除门控）：条目可删当且仅当所有配对设备的
    /// lastSyncHLC 均已追平该行 hlc（无 NULL、无更小游标）；无配对设备时恒可删。
    /// 被挡下的条目不写 tombstone、不删行，留待下次触发。
    public func purgeExpiredTrash(cycleDays: Int) throws -> Int {
        if cycleDays <= 0 { return 0 }
        let cutoff = Self.wallClockMillis() - cycleDays * 86_400_000
        return try dbQueue.write { db in
            try self.purgeMatching(db, where: """
                "status" = 'trashed' AND "trashedAt" < ?
                AND NOT EXISTS (
                    SELECT 1 FROM "sync_peers"
                    WHERE "lastSyncHLC" IS NULL OR "lastSyncHLC" < "task_items"."hlc"
                )
                """,
                filterArguments: [cutoff.databaseValue])
        }
    }

    public func purgeAllTrashed() throws -> Int {
        try dbQueue.write { db in
            try self.purgeMatching(db, where: "\"status\" = 'trashed'", filterArguments: [])
        }
    }

    public func item(_ id: String) throws -> TaskItem? {
        try dbQueue.read { db in
            try TaskItem.fetchOne(db, sql: "SELECT * FROM \"task_items\" WHERE \"id\" = ?", arguments: [id])
        }
    }

    private func reload(_ id: String) throws -> TaskItem {
        guard let item = try self.item(id) else {
            throw MonotaskError.itemNotFound(id: id)
        }
        return item
    }

    /// 物理删除前必先写 tombstone：同步侧靠它传播删除事件（contracts/schema.md 物理删除门控）。
    private func purgeMatching(_ db: Database, where clause: String, filterArguments: [DatabaseValue]) throws -> Int {
        let expired = try TaskItem.fetchAll(
            db, sql: "SELECT * FROM \"task_items\" WHERE \(clause)",
            arguments: StatementArguments(filterArguments))
        for item in expired {
            let stamp = try self.stamp()
            try db.execute(
                sql: "INSERT OR REPLACE INTO \"tombstones\" (\"recordType\", \"recordID\", \"hlc\", \"deletedAt\") VALUES ('task_item', ?, ?, ?)",
                arguments: [item.id, stamp.hlc, stamp.updatedAt])
        }
        guard !expired.isEmpty else { return 0 }
        let placeholders = expired.map { _ in "?" }.joined(separator: ",")
        try db.execute(
            sql: "DELETE FROM \"task_items\" WHERE \"id\" IN (\(placeholders))",
            arguments: StatementArguments(expired.map { $0.id }))
        return expired.count
    }
}
