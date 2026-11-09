import GRDB
import XCTest
@testable import MonotaskCore

final class MigrationTests: XCTestCase {
    func test_v1FileUpgradesToV2AddingParentIDAndKeepingRows() throws {
        let path = TestHelpers.tempDatabasePath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let v1Queue = try DatabaseQueue(path: path)
        try Schema.v1.migrate(v1Queue)
        try v1Queue.write { db in
            try db.execute(
                sql: """
                INSERT INTO "tags" ("id", "name", "isGroup", "deleted", "hlc", "updatedAt")
                VALUES ('t1', '工作', 1, 0, '0000000000000001-00000-a1b2c3d4', 1)
                """)
        }

        let db = try AppDatabase(path: path)
        XCTAssertTrue(try TestHelpers.columnNames(db, table: "tags").contains("parentID"), "v2 必须补 parentID 列")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT name FROM tags WHERE id = 't1'"), "工作", "迁移不丢行")
        XCTAssertNil(try TestHelpers.queryString(db, "SELECT parentID FROM tags WHERE id = 't1'"), "新列默认空")
    }

    func test_freshDatabaseMigratesStraightToV2() throws {
        let db = try TestHelpers.makeDatabase()
        XCTAssertEqual(try db.dbQueue.read { try Schema.migrator.appliedMigrations($0) }, ["v1", "v2"])
        XCTAssertTrue(try TestHelpers.columnNames(db, table: "tags").contains("parentID"))
    }

    func test_reopeningDoesNotRerunMigrations() throws {
        let path = TestHelpers.tempDatabasePath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        _ = try AppDatabase(path: path)

        let reopened = try AppDatabase(path: path)
        XCTAssertEqual(try reopened.dbQueue.read { try Schema.migrator.appliedMigrations($0) }, ["v1", "v2"])
        XCTAssertEqual(try TestHelpers.queryInt(reopened, "SELECT COUNT(*) FROM grdb_migrations"), 2)
    }
}
