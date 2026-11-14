import GRDB
import XCTest
@testable import MonotaskCore

/// 回收站 purge 同步门控（contracts/schema.md「物理删除门控」+ data-sync.md）：
/// 到期条目须满足「该行 hlc ≤ 所有已配对设备 lastSyncHLC」才可物理删除。
final class PurgeGatingTests: XCTestCase {
    @discardableResult
    private func seedTrashed(_ db: AppDatabase, id: String, ageDays: Int = 40) throws -> TaskItem {
        try TestHelpers.seedItem(db, id: id, kind: .action, status: .trashed,
                                 trashedAt: AppDatabase.wallClockMillis() - ageDays * 86_400_000)
    }

    private func seedPeer(_ db: AppDatabase, id: String, lastSyncHLC: String?) throws {
        try db.dbQueue.write { d in
            try d.execute(
                sql: "INSERT INTO \"sync_peers\" (\"peerID\", \"lastSyncHLC\") VALUES (?, ?)",
                arguments: [id, lastSyncHLC])
        }
    }

    private func tombstoneCount(_ db: AppDatabase, recordID: String) throws -> Int {
        try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM \"tombstones\" WHERE \"recordID\" = ?", arguments: [recordID]) ?? 0
    }

    func test_expiredItemWithNoPeersIsPurgedWithTombstone() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try seedTrashed(db, id: "t-1")

        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 1, "无配对设备恒可删（回归，iOS 无配对代码）")
        XCTAssertNil(try db.item("t-1"))
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-1"), 1, "物理删除前先写 tombstone")
    }

    func test_peerWithNullCursorBlocksPurgeWithoutTombstone() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try seedTrashed(db, id: "t-1")
        try seedPeer(db, id: "peer-null", lastSyncHLC: nil)

        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 0, "从未同步的设备（游标 NULL）挡下删除")
        XCTAssertNotNil(try db.item("t-1"), "被挡下的条目保留，留待下次触发")
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-1"), 0, "被挡下不写 tombstone")
    }

    func test_peerCursorBehindItemHlcRetainsItem() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try seedTrashed(db, id: "t-1")
        let hlc = try XCTUnwrap(try db.item("t-1")).hlc
        try seedPeer(db, id: "peer-behind", lastSyncHLC: "0000000000000000-00000-00000000")

        XCTAssertTrue("0000000000000000-00000-00000000" < hlc, "前置：构造的游标确实小于条目 hlc")
        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 0, "游标 < 条目 hlc：设备尚未接收该变更，保留")
        XCTAssertNotNil(try db.item("t-1"))
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-1"), 0)
    }

    func test_peerCursorAtOrAheadOfItemHlcAllowsPurge() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try seedTrashed(db, id: "t-old")
        _ = try seedTrashed(db, id: "t-new")
        let oldHlc = try XCTUnwrap(try db.item("t-old")).hlc
        let newHlc = try XCTUnwrap(try db.item("t-new")).hlc
        XCTAssertTrue(oldHlc < newHlc, "前置：后插入的条目 hlc 更大")
        // 游标 == t-old.hlc：t-old 达标（相等即可删）；t-new 未确认（游标 < hlc）。
        try seedPeer(db, id: "peer-at", lastSyncHLC: oldHlc)

        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 1, "仅 hlc ≤ 游标的到期条目被删")
        XCTAssertNil(try db.item("t-old"), "游标 == hlc：已确认，可删")
        XCTAssertNotNil(try db.item("t-new"), "游标 < hlc：未确认，保留")
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-old"), 1)
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-new"), 0)

        try db.dbQueue.write { d in
            try d.execute(sql: "UPDATE \"sync_peers\" SET \"lastSyncHLC\" = ? WHERE \"peerID\" = 'peer-at'",
                          arguments: [newHlc + "0"])
        }
        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 1, "游标推进超过 hlc 后下次触发补删")
        XCTAssertNil(try db.item("t-new"))
    }

    func test_multiplePeersTakeStrictestAnyUnconfirmedRetains() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try seedTrashed(db, id: "t-old")
        _ = try seedTrashed(db, id: "t-new")
        let newHlc = try XCTUnwrap(try db.item("t-new")).hlc
        try seedPeer(db, id: "peer-caught-up", lastSyncHLC: newHlc)
        try seedPeer(db, id: "peer-never", lastSyncHLC: nil)

        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 0, "任一设备未确认即保留（取最严）")
        XCTAssertNotNil(try db.item("t-old"))
        XCTAssertNotNil(try db.item("t-new"))
        let stones = (try tombstoneCount(db, recordID: "t-old")) + (try tombstoneCount(db, recordID: "t-new"))
        XCTAssertEqual(stones, 0, "被挡下的条目一律不写 tombstone")

        try db.dbQueue.write { d in
            try d.execute(sql: "UPDATE \"sync_peers\" SET \"lastSyncHLC\" = ? WHERE \"peerID\" = 'peer-never'",
                          arguments: [newHlc])
        }
        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 2, "全部设备确认后一起删")
        XCTAssertNil(try db.item("t-old"))
        XCTAssertNil(try db.item("t-new"))
    }

    func test_purgeAllTrashedIgnoresGating() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try seedTrashed(db, id: "t-expired")
        _ = try seedTrashed(db, id: "t-fresh", ageDays: 1)
        try seedPeer(db, id: "peer-never", lastSyncHLC: nil)

        XCTAssertEqual(try db.purgeAllTrashed(), 2, "手动清空回收站不受同步门控影响（boxes.md 用户显式动作）")
        XCTAssertNil(try db.item("t-expired"))
        XCTAssertNil(try db.item("t-fresh"), "清空连未到期条目一并物理删除")
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-expired"), 1, "清空仍先写 tombstones")
        XCTAssertEqual(try tombstoneCount(db, recordID: "t-fresh"), 1)
    }
}
