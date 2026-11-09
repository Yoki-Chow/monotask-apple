import GRDB
import XCTest
@testable import MonotaskCore

final class AppDatabaseTests: XCTestCase {
    func test_schemaContainsAllSevenContractTables() throws {
        let db = try TestHelpers.makeDatabase()
        let names = try db.dbQueue.read { d in
            try String.fetchAll(d, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
        }
        for expected in ["task_items", "tags", "item_tags", "tombstones", "sync_peers", "sync_log", "local_meta"] {
            XCTAssertTrue(names.contains(expected), "\(expected) missing")
        }
    }

    func test_captureLandsFullFieldsAsContractTextValues() async throws {
        let db = try TestHelpers.makeDatabase()
        let item = try db.capture(title: "买牛奶", note: "下班顺路")

        XCTAssertEqual(item.title, "买牛奶")
        XCTAssertEqual(item.note, "下班顺路")
        XCTAssertEqual(item.kind, .inbox)
        XCTAssertEqual(item.status, .inbox)
        XCTAssertFalse(item.id.isEmpty)
        XCTAssertFalse(item.hlc.isEmpty)

        let inbox = try await TestHelpers.firstValue(of: db.watchInbox())
        XCTAssertTrue(inbox.contains { $0.id == item.id }, "收集条目应出现在收件箱投影")

        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT kind FROM task_items WHERE id = ?", arguments: [item.id]),
                       "inbox", "kind 必须按契约 TEXT 值落库")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT status FROM task_items WHERE id = ?", arguments: [item.id]),
                       "inbox", "status 必须按契约 TEXT 值落库")
        XCTAssertNotNil(try TestHelpers.queryString(db, "SELECT hlc FROM task_items WHERE id = ?", arguments: [item.id]))
    }

    func test_foreignKeysPragmaIsEnabled() throws {
        let db = try TestHelpers.makeDatabase()
        let enabled = try db.dbQueue.read { try Int.fetchOne($0, sql: "PRAGMA foreign_keys") }
        XCTAssertEqual(enabled, 1)
    }

    func test_hardDeletingProjectNullsChildParentIDWithoutCascade() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "p-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active, parentID: "p-1")

        try db.dbQueue.write { d in
            try d.execute(sql: "DELETE FROM task_items WHERE id = ?", arguments: ["p-1"])
        }

        let child = try db.item("a-1")
        XCTAssertNotNil(child, "子行动不得级联删除")
        XCTAssertNil(child?.parentID, "ON DELETE SET NULL")
    }

    func test_tagsCarryParentIDColumn() throws {
        let db = try TestHelpers.makeDatabase()
        XCTAssertTrue(try TestHelpers.columnNames(db, table: "tags").contains("parentID"), "两级分组需要真实父子边")
    }

    func test_memoryDatabaseDeviceIdIsLowercaseUuidAndDrivesNodeId() throws {
        let db = try TestHelpers.makeDatabase()
        XCTAssertEqual(db.deviceId.count, 36)
        XCTAssertEqual(db.deviceId, db.deviceId.lowercased(), "deviceId 必须是小写 UUIDv4")
        let compact = db.deviceId.replacingOccurrences(of: "-", with: "")
        XCTAssertEqual(db.hlcClock.nodeId, String(compact.prefix(8)))
        XCTAssertTrue(Hlc.isValidNodeId(db.hlcClock.nodeId))
    }

    func test_fileBackedDatabasePersistsItemsAndDeviceIdAcrossReopen() throws {
        let path = TestHelpers.tempDatabasePath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let first = try AppDatabase(path: path)
        let captured = try first.capture(title: "持久化")

        let second = try AppDatabase(path: path)
        let reloaded = try second.item(captured.id)
        XCTAssertEqual(reloaded?.title, "持久化")
        XCTAssertEqual(reloaded?.hlc, captured.hlc)
        XCTAssertEqual(second.deviceId, first.deviceId)
    }
}
