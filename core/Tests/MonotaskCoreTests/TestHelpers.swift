import GRDB
import XCTest
@testable import MonotaskCore

enum TestHelpers {
    static func makeDatabase() throws -> AppDatabase {
        try AppDatabase(path: nil)
    }

    static func tempDatabasePath() -> String {
        let directory = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("monotask-core-" + UUID().uuidString)
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        return (directory as NSString).appendingPathComponent("db.sqlite")
    }

    @discardableResult
    static func seedItem(_ db: AppDatabase, id: String, kind: Kind = .inbox, status: Status = .inbox,
                         title: String? = nil, note: String? = nil, parentID: String? = nil,
                         scheduledAt: Int? = nil, estimatedMinutes: Int? = nil, recurrenceDays: Int? = nil,
                         trashedAt: Int? = nil, updatedAt: Int = 0) throws -> TaskItem {
        let row = TaskItem(id: id, kind: kind, title: title ?? "T-\(id)", note: note, parentID: parentID,
                           status: status, scheduledAt: scheduledAt, estimatedMinutes: estimatedMinutes,
                           recurrenceDays: recurrenceDays, trashedAt: trashedAt,
                           hlc: try db.hlcClock.tick().value, updatedAt: updatedAt)
        try db.dbQueue.write { d in
            try d.execute(
                sql: """
                INSERT INTO "task_items" ("id", "kind", "title", "note", "parentID", "status", "scheduledAt", "estimatedMinutes", "recurrenceDays", "trashedAt", "hlc", "updatedAt")
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [row.id, row.kind, row.title, row.note, row.parentID, row.status,
                            row.scheduledAt, row.estimatedMinutes, row.recurrenceDays, row.trashedAt,
                            row.hlc, row.updatedAt])
        }
        return row
    }

    static func seedTag(_ db: AppDatabase, id: String, name: String, parentID: String? = nil,
                        isGroup: Bool = false) throws {
        try db.dbQueue.write { d in
            let hlc = try db.hlcClock.tick().value
            try d.execute(
                sql: """
                INSERT INTO "tags" ("id", "name", "parentID", "isGroup", "deleted", "hlc", "updatedAt")
                VALUES (?, ?, ?, ?, 0, ?, 0)
                """,
                arguments: [id, name, parentID, isGroup, hlc])
        }
    }

    static func seedItemTag(_ db: AppDatabase, itemID: String, tagID: String) throws {
        try db.dbQueue.write { d in
            let hlc = try db.hlcClock.tick().value
            try d.execute(
                sql: "INSERT INTO \"item_tags\" (\"itemID\", \"tagID\", \"hlc\", \"updatedAt\") VALUES (?, ?, ?, 0)",
                arguments: [itemID, tagID, hlc])
        }
    }

    static func firstValue(of feed: ItemsFeed) async throws -> [TaskItem] {
        var iterator = feed.makeAsyncIterator()
        guard let first = try await iterator.next() else {
            XCTFail("ItemsFeed 未发射首值")
            return []
        }
        return first
    }

    static func queryString(_ db: AppDatabase, _ sql: String,
                            arguments: StatementArguments = StatementArguments()) throws -> String? {
        try db.dbQueue.read { d in
            try String.fetchOne(d, sql: sql, arguments: arguments)
        }
    }

    static func queryInt(_ db: AppDatabase, _ sql: String,
                         arguments: StatementArguments = StatementArguments()) throws -> Int? {
        try db.dbQueue.read { d in
            try Int.fetchOne(d, sql: sql, arguments: arguments)
        }
    }

    static func queryStringAll(_ db: AppDatabase, _ sql: String,
                               arguments: StatementArguments = StatementArguments()) throws -> [String] {
        try db.dbQueue.read { d in
            try String.fetchAll(d, sql: sql, arguments: arguments)
        }
    }

    static func columnNames(_ db: AppDatabase, table: String) throws -> [String] {
        try db.dbQueue.read { d in
            try String.fetchAll(d, sql: "SELECT name FROM pragma_table_info(?)", arguments: [table])
        }
    }
}
