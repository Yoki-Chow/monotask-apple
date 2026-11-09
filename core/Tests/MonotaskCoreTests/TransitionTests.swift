import XCTest
@testable import MonotaskCore

final class TransitionTests: XCTestCase {
    private var now = 1_700_000_000_000

    override func setUp() {
        super.setUp()
        now = 1_700_000_000_000
    }

    private func makeService(_ db: AppDatabase) -> TransitionService {
        TransitionService(database: db, nowMillis: { self.now })
    }

    private func assertMonotaskError<T>(_ expression: @autoclosure () throws -> T, _ expected: MonotaskError,
                                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertEqual(error as? MonotaskError, expected, file: file, line: line)
        }
    }

    func test_classifyToActionYieldsIndependentActiveActionWithAdvancedHlc() async throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        let captured = try db.capture(title: "写周报")
        let before = captured.hlc

        let result = try tx.classify(captured.id, to: .toAction)

        XCTAssertEqual(result.kind, .action)
        XCTAssertEqual(result.status, .active)
        XCTAssertNil(result.parentID)
        XCTAssertGreaterThan(result.hlc, before, "hlc 必须前进")

        let inbox = try await TestHelpers.firstValue(of: db.watchInbox())
        XCTAssertFalse(inbox.contains { $0.id == captured.id }, "归类后收件箱不再包含该条目")
    }

    func test_classifyToProjectActionMountsUnderProject() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "inbox-1")

        let result = try tx.classify("inbox-1", to: .toProjectAction(projectID: "proj-1"))

        XCTAssertEqual(result.kind, .action)
        XCTAssertEqual(result.parentID, "proj-1")
        XCTAssertEqual(result.status, .active)
    }

    func test_classifyToWaitingAndSomedaySetKind() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "w-1")
        _ = try TestHelpers.seedItem(db, id: "s-1")

        let waiting = try tx.classify("w-1", to: .toWaiting)
        XCTAssertEqual(waiting.kind, .waiting)
        XCTAssertEqual(waiting.status, .active)

        let someday = try tx.classify("s-1", to: .toSomeday)
        XCTAssertEqual(someday.kind, .someday)
        XCTAssertEqual(someday.status, .active)
    }

    func test_classifyToTrashStampsTrashedAtKeepingKind() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "t-1")

        let result = try tx.classify("t-1", to: .toTrash)

        XCTAssertEqual(result.status, .trashed)
        XCTAssertEqual(result.trashedAt, now)
        XCTAssertEqual(result.kind, .inbox)
    }

    func test_classifyRejectsNonInboxItems() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "x-1", kind: .action, status: .active)

        assertMonotaskError(try tx.classify("x-1", to: .toAction),
                            .illegalTransition(method: "classify", kind: .action, status: .active))
    }

    func test_classifyRejectsMissingItem() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)

        assertMonotaskError(try tx.classify("nope", to: .toAction), .itemNotFound(id: "nope"))
    }

    func test_classifyToProjectActionRejectsNonProjectTargetAndRollsBack() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "plain-1", kind: .action, status: .active)
        _ = try TestHelpers.seedItem(db, id: "inbox-1")

        assertMonotaskError(try tx.classify("inbox-1", to: .toProjectAction(projectID: "plain-1")),
                            .targetNotProject(id: "plain-1"))
        XCTAssertEqual(try db.item("inbox-1")?.status, .inbox, "迁移应整体失败，收件箱条目不变")
    }

    func test_toInboxClearsScheduledAtParentIDAndTrashedAt() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active,
                                      parentID: "proj-1", scheduledAt: 12_345)

        let result = try tx.toInbox("a-1")

        XCTAssertEqual(result.kind, .inbox)
        XCTAssertEqual(result.status, .inbox)
        XCTAssertNil(result.parentID)
        XCTAssertNil(result.scheduledAt)
        XCTAssertNil(result.trashedAt)
    }

    func test_completeKeepsParentIDAndScheduledAt() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active,
                                      parentID: "proj-1", scheduledAt: 999)

        let result = try tx.complete("a-1")

        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.parentID, "proj-1")
        XCTAssertEqual(result.scheduledAt, 999)
    }

    func test_completeRecurringArchivesOldAndDerivesTaggedNewInstance() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        try TestHelpers.seedTag(db, id: "tag-1", name: "在家中")
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "r-1", kind: .action, status: .active,
                                      note: "备注", parentID: "proj-1", estimatedMinutes: 30,
                                      scheduledAt: now, recurrenceDays: 7)
        try TestHelpers.seedItemTag(db, itemID: "r-1", tagID: "tag-1")

        let old = try tx.complete("r-1")
        XCTAssertEqual(old.status, .archived)

        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM task_items WHERE title = ?",
                                                arguments: ["T-r-1"]), 2)
        let newId = try TestHelpers.queryString(
            db, "SELECT id FROM task_items WHERE id != ? AND title = ?", arguments: ["r-1", "T-r-1"])
        XCTAssertNotNil(newId)
        let newID = newId!

        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT kind FROM task_items WHERE id = ?", arguments: [newID]), "action")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT status FROM task_items WHERE id = ?", arguments: [newID]), "active")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT note FROM task_items WHERE id = ?", arguments: [newID]), "备注")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT parentID FROM task_items WHERE id = ?", arguments: [newID]), "proj-1")
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT estimatedMinutes FROM task_items WHERE id = ?", arguments: [newID]), 30)
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT recurrenceDays FROM task_items WHERE id = ?", arguments: [newID]), 7)
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT scheduledAt FROM task_items WHERE id = ?", arguments: [newID]),
                       now + 7 * 86_400_000, "新实例日程 = 完成时刻 + N 天")

        XCTAssertEqual(try TestHelpers.queryStringAll(db, "SELECT tagID FROM item_tags WHERE itemID = ?", arguments: [newID]),
                       ["tag-1"], "标签随派生复制")

        let newHlc = try TestHelpers.queryString(db, "SELECT hlc FROM task_items WHERE id = ?", arguments: [newID])
        XCTAssertNotEqual(newHlc, old.hlc, "新旧实例 hlc 必须不同")
        XCTAssertGreaterThan(newHlc!, old.hlc)
    }

    func test_completeAcceptsProject() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "p-1", kind: .project, status: .active)

        let result = try tx.complete("p-1")

        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.kind, .project)
    }

    func test_archiveOnlyFromCompletedAndRestoreRoundTripsKindAndParentID() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active, parentID: "proj-1")

        assertMonotaskError(try tx.archive("a-1"), .illegalTransition(method: "archive", kind: .action, status: .active))

        _ = try tx.complete("a-1")
        let archived = try tx.archive("a-1")
        XCTAssertEqual(archived.status, .archived)

        let restored = try tx.restore("a-1")
        XCTAssertEqual(restored.status, .active)
        XCTAssertEqual(restored.kind, .action)
        XCTAssertEqual(restored.parentID, "proj-1")
    }

    func test_trashActiveOkArchivedRejectedRepeatIdempotent() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active)
        _ = try TestHelpers.seedItem(db, id: "a-2", kind: .action, status: .archived)

        let trashed = try tx.trash("a-1")
        XCTAssertEqual(trashed.status, .trashed)
        XCTAssertEqual(trashed.trashedAt, now)

        let again = try tx.trash("a-1")
        XCTAssertEqual(again.trashedAt, trashed.trashedAt, "重复 trash 幂等，trashedAt 不变")

        assertMonotaskError(try tx.trash("a-2"), .illegalTransition(method: "trash", kind: .action, status: .archived))
    }

    func test_projectDemoteToInboxDetachesChildrenInOneBatchStamp() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        let project = try db.createItem(kind: .project, title: "P")
        let c1 = try db.createItem(kind: .action, title: "C1", parentID: project.id)
        let c2 = try db.createItem(kind: .action, title: "C2", parentID: project.id)

        let back = try tx.toInbox(project.id)

        XCTAssertEqual(back.kind, .inbox)
        XCTAssertEqual(back.status, .inbox)

        let c1Reloaded = try db.item(c1.id)
        let c2Reloaded = try db.item(c2.id)
        XCTAssertNil(c1Reloaded?.parentID, "子行动脱离挂载")
        XCTAssertNil(c2Reloaded?.parentID, "子行动脱离挂载")
        XCTAssertGreaterThan(c1Reloaded!.hlc, c1.hlc, "脱离也是数据变更")
        XCTAssertEqual(c1Reloaded!.hlc, c2Reloaded!.hlc, "批量脱离共用一次新 tick 打标")
    }
}
