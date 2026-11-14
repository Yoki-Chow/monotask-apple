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

        let result = try tx.classify(captured.id, to: .toAction())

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

        assertMonotaskError(try tx.classify("x-1", to: .toAction()),
                            .illegalTransition(method: "classify", kind: .action, status: .active))
    }

    func test_classifyRejectsMissingItem() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)

        assertMonotaskError(try tx.classify("nope", to: .toAction()), .itemNotFound(id: "nope"))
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
                                      note: "备注", parentID: "proj-1",
                                      scheduledAt: now, estimatedMinutes: 30, recurrenceDays: 7)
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

    // MARK: - 新增归类目标（toReference / toNewProject / 携日程归类）

    func test_classifyToReferenceYieldsActiveReference() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "ref-1")

        let result = try tx.classify("ref-1", to: .toReference)

        XCTAssertEqual(result.kind, .reference, "判断是 reference 的唯一到达路径（judge.md 判据 10）")
        XCTAssertEqual(result.status, .active)
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT kind FROM task_items WHERE id = ?", arguments: ["ref-1"]),
                       "reference", "落库 kind = reference")
    }

    func test_classifyToNewProjectKeepsCardTitleAsProjectName() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "np-1", title: "装修新家")

        let result = try tx.classify("np-1", to: .toNewProject)

        XCTAssertEqual(result.kind, .project, "卡片本身转为项目容器（judge.md 判据 11/13）")
        XCTAssertEqual(result.status, .active)
        XCTAssertEqual(result.title, "装修新家", "项目名 = 卡片当前标题，不改 title")
        XCTAssertNil(result.parentID, "不是挂为某项目的子行动")
    }

    func test_toNewProjectUndoViaToInboxDetachesChildrenLikeProjectRecycle() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "np-1", title: "P")
        _ = try tx.classify("np-1", to: .toNewProject)
        _ = try TestHelpers.seedItem(db, id: "c-1", kind: .action, status: .active, parentID: "np-1")

        let back = try tx.toInbox("np-1")

        XCTAssertEqual(back.kind, .inbox, "撤回新建项目走项目回炉同款规则（judge.md Gotchas）")
        XCTAssertEqual(back.status, .inbox)
        XCTAssertNil(try db.item("c-1")?.parentID, "项目回炉时子行动挂载一并脱离")
    }

    func test_classifyToActionWithScheduledAtWritesIt() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "a-1")

        let result = try tx.classify("a-1", to: .toAction(scheduledAt: now + 86_400_000))

        XCTAssertEqual(result.kind, .action)
        XCTAssertEqual(result.status, .active)
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT scheduledAt FROM task_items WHERE id = ?", arguments: ["a-1"]),
                       now + 86_400_000, "延迟执行选了日期 = 带日程行动（judge.md 判据 15）")
    }

    func test_classifyToActionWithoutScheduledAtKeepsOriginal() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "a-1", scheduledAt: 12_345)

        let result = try tx.classify("a-1", to: .toAction())

        XCTAssertEqual(result.kind, .action)
        XCTAssertEqual(result.status, .active)
        XCTAssertEqual(result.scheduledAt, 12_345, "不携带日期 = absent = keep，原 scheduledAt 不被改动")
    }

    func test_classifyToProjectActionWithAndWithoutScheduledAt() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "in-1", scheduledAt: 777)
        _ = try TestHelpers.seedItem(db, id: "in-2")

        let untouched = try tx.classify("in-1", to: .toProjectAction(projectID: "proj-1"))
        XCTAssertEqual(untouched.parentID, "proj-1")
        XCTAssertEqual(untouched.scheduledAt, 777, "不携带日期时原 scheduledAt 不被改动")

        let scheduled = try tx.classify("in-2", to: .toProjectAction(projectID: "proj-1", scheduledAt: now))
        XCTAssertEqual(scheduled.parentID, "proj-1")
        XCTAssertEqual(scheduled.scheduledAt, now, "携带日期 = 该项目下带日程子行动")
    }

    // MARK: - classifyAndComplete（引导「立即执行 → 完成」）

    func test_classifyAndCompleteWithoutProjectYieldsIndependentCompletedAction() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "cc-1")

        let result = try tx.classifyAndComplete("cc-1")

        XCTAssertEqual(result.kind, .action)
        XCTAssertEqual(result.status, .completed, "不关联直接完成 = 独立已完成行动（judge.md 判据 14）")
        XCTAssertNil(result.parentID)
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM task_items"), 1, "不走周期派生，不新增实例")
    }

    func test_classifyAndCompleteWithProjectYieldsCompletedChildAction() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "cc-1")

        let result = try tx.classifyAndComplete("cc-1", projectID: "proj-1")

        XCTAssertEqual(result.kind, .action)
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.parentID, "proj-1", "关联已有项目 X 后完成 = X 的已完成子行动（judge.md 判据 14）")
        XCTAssertEqual(try db.item("cc-1")?.parentID, "proj-1", "挂载关系已落库")
    }

    func test_classifyAndCompleteRejectsNonProjectTargetAndRollsBack() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "plain-1", kind: .action, status: .active)
        _ = try TestHelpers.seedItem(db, id: "cc-1")

        assertMonotaskError(try tx.classifyAndComplete("cc-1", projectID: "plain-1"),
                            .targetNotProject(id: "plain-1"))
        XCTAssertEqual(try db.item("cc-1")?.status, .inbox, "单事务整体回滚，卡片仍在收件箱")
    }

    func test_classifyAndCompleteRejectsNonInboxItem() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "x-1", kind: .action, status: .active)

        assertMonotaskError(try tx.classifyAndComplete("x-1"),
                            .illegalTransition(method: "classifyAndComplete", kind: .action, status: .active))
    }

    func test_classifyAndCompleteUndoGoesStraightFromCompletedToInbox() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "proj-1", kind: .project, status: .active)
        _ = try TestHelpers.seedItem(db, id: "cc-1")
        _ = try tx.classifyAndComplete("cc-1", projectID: "proj-1")

        let back = try tx.toInbox("cc-1")

        XCTAssertEqual(back.kind, .inbox, "撤回立即执行的卡从已完成直达收件箱（judge.md 判据 14 撤回）")
        XCTAssertEqual(back.status, .inbox)
        XCTAssertNil(back.parentID, "回炉脱离挂载")
    }

    // MARK: - toInbox 对 completed 放行

    func test_toInboxAcceptsCompletedButRejectsArchived() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "done-1", kind: .action, status: .completed)
        _ = try TestHelpers.seedItem(db, id: "arc-1", kind: .action, status: .archived)

        let back = try tx.toInbox("done-1")
        XCTAssertEqual(back.kind, .inbox)
        XCTAssertEqual(back.status, .inbox, "completed 放行：撤回不经活跃行动")

        assertMonotaskError(try tx.toInbox("arc-1"),
                            .illegalTransition(method: "toInbox", kind: .action, status: .archived))
    }

    // MARK: - completeApplyingArchivePolicy（归档方式策略）

    /// 测试直写 local_meta（归档方式持久化在 KV 表，不依赖其他 API）。
    private func seedArchiveMode(_ db: AppDatabase, _ value: String) throws {
        try db.dbQueue.write { d in
            try d.execute(
                sql: "INSERT OR REPLACE INTO \"local_meta\" (\"key\", \"value\") VALUES ('archiveMode', ?)",
                arguments: [value])
        }
    }

    func test_completeApplyingArchivePolicyDefaultsToAutoWhenMetaAbsent() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active)

        let result = try tx.completeApplyingArchivePolicy("a-1")

        XCTAssertEqual(result.status, .archived, "未设置 archiveMode（nil）默认自动归档")
    }

    func test_completeApplyingArchivePolicyAutoArchives() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active)
        try seedArchiveMode(db, "auto")

        let result = try tx.completeApplyingArchivePolicy("a-1")

        XCTAssertEqual(result.status, .archived, "archiveMode = auto：completed 直达 archived")
    }

    func test_completeApplyingArchivePolicyManualStaysCompleted() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        _ = try TestHelpers.seedItem(db, id: "a-1", kind: .action, status: .active)
        try seedArchiveMode(db, "manual")

        let result = try tx.completeApplyingArchivePolicy("a-1")

        XCTAssertEqual(result.status, .completed, "手动归档：完成停留在已完成，不进归档（settings.md 判据 6）")
    }

    func test_completeApplyingArchivePolicyRecurringArchivesRegardlessOfManualMode() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        try seedArchiveMode(db, "manual")
        _ = try TestHelpers.seedItem(db, id: "r-1", kind: .action, status: .active,
                                      scheduledAt: now, recurrenceDays: 7)

        let old = try tx.completeApplyingArchivePolicy("r-1")

        XCTAssertEqual(old.status, .archived, "循环旧实例完成即归档，例外于归档方式设置（actions.md）")
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM task_items WHERE title = ?",
                                                arguments: ["T-r-1"]), 2, "周期派生照常进行")
    }

    func test_completeApplyingArchivePolicyRecurringUnderAutoSkipsDoubleArchive() throws {
        let db = try TestHelpers.makeDatabase()
        let tx = makeService(db)
        try seedArchiveMode(db, "auto")
        _ = try TestHelpers.seedItem(db, id: "r-1", kind: .action, status: .active,
                                      scheduledAt: now, recurrenceDays: 3)

        let old = try tx.completeApplyingArchivePolicy("r-1")

        XCTAssertEqual(old.status, .archived, "循环旧实例 complete 后已直达 archived")
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM task_items WHERE title = ?",
                                                arguments: ["T-r-1"]), 2, "自动模式下也不重复归档、不重复派生")
    }
}
