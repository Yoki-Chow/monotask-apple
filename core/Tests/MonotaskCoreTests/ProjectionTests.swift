import GRDB
import XCTest
@testable import MonotaskCore

final class ProjectionTests: XCTestCase {
    func test_eachWatchContainsOnlyItsOwnKindStatusSlice() async throws {
        let db = try TestHelpers.makeDatabase()
        let action = try db.createItem(kind: .action, title: "a")
        _ = try db.createItem(kind: .waiting, title: "w")
        _ = try db.createItem(kind: .someday, title: "s")
        _ = try db.createItem(kind: .reference, title: "r")
        let project = try db.createItem(kind: .project, title: "p")
        let child = try db.createItem(kind: .action, title: "child", parentID: project.id)

        let actionIds = Set(try await TestHelpers.firstValue(of: db.watchActions()).map(\.id))
        XCTAssertTrue(actionIds.contains(action.id))
        XCTAssertTrue(actionIds.contains(child.id))

        let waitingTitles = try await TestHelpers.firstValue(of: db.watchWaiting()).map(\.title)
        XCTAssertEqual(waitingTitles, ["w"])
        let somedayTitles = try await TestHelpers.firstValue(of: db.watchSomeday()).map(\.title)
        XCTAssertEqual(somedayTitles, ["s"])
        let referenceTitles = try await TestHelpers.firstValue(of: db.watchReference()).map(\.title)
        XCTAssertEqual(referenceTitles, ["r"])
        let projectTitles = try await TestHelpers.firstValue(of: db.watchProjects()).map(\.title)
        XCTAssertEqual(projectTitles, ["p"])
        let childrenIds = try await TestHelpers.firstValue(of: db.watchChildren(projectID: project.id)).map(\.id)
        XCTAssertEqual(childrenIds, [child.id])
        let archived = try await TestHelpers.firstValue(of: db.watchArchived())
        XCTAssertTrue(archived.isEmpty)
        let trashed = try await TestHelpers.firstValue(of: db.watchTrashed())
        XCTAssertTrue(trashed.isEmpty)
    }

    func test_watchActionsOrdersScheduledBeforeUnscheduled() async throws {
        let db = try TestHelpers.makeDatabase()
        _ = try db.createItem(kind: .action, title: "无日程")
        _ = try db.createItem(kind: .action, title: "晚", scheduledAt: 2000)
        _ = try db.createItem(kind: .action, title: "早", scheduledAt: 1000)

        let titles = try await TestHelpers.firstValue(of: db.watchActions()).map(\.title)
        XCTAssertEqual(titles, ["早", "晚", "无日程"])
    }

    func test_watchActionsTaggedMatchesDirectOrParentProjectMount() async throws {
        let db = try TestHelpers.makeDatabase()
        let project = try db.createItem(kind: .project, title: "P")
        let child = try db.createItem(kind: .action, title: "C", parentID: project.id)
        let direct = try db.createItem(kind: .action, title: "A")
        let untagged = try db.createItem(kind: .action, title: "B")
        try TestHelpers.seedTag(db, id: "errand", name: "跑腿")
        try TestHelpers.seedItemTag(db, itemID: project.id, tagID: "errand")
        try TestHelpers.seedItemTag(db, itemID: direct.id, tagID: "errand")

        let ids = Set(try await TestHelpers.firstValue(of: db.watchActionsTagged(["errand"])).map(\.id))
        XCTAssertTrue(ids.contains(direct.id), "直接挂标签命中")
        XCTAssertTrue(ids.contains(child.id), "父项目挂标签命中")
        XCTAssertFalse(ids.contains(untagged.id))

        let untaggedByEmpty = try await TestHelpers.firstValue(of: db.watchActionsTagged([]))
        XCTAssertTrue(untaggedByEmpty.isEmpty, "空集恒空")
    }

    func test_watchProjectsAndChildrenExcludeByStatus() async throws {
        let db = try TestHelpers.makeDatabase()
        let project = try db.createItem(kind: .project, title: "P1")
        _ = try TestHelpers.seedItem(db, id: "p-2", kind: .project, status: .archived)
        _ = try TestHelpers.seedItem(db, id: "p-3", kind: .project, status: .trashed, trashedAt: 5)
        _ = try TestHelpers.seedItem(db, id: "c-active", kind: .action, status: .active, parentID: project.id)
        _ = try TestHelpers.seedItem(db, id: "c-inbox", kind: .action, status: .inbox, parentID: project.id)

        let projectIds = try await TestHelpers.firstValue(of: db.watchProjects()).map(\.id)
        XCTAssertEqual(projectIds, [project.id], "projects 排除 archived/trashed")
        let childrenIds = try await TestHelpers.firstValue(of: db.watchChildren(projectID: project.id)).map(\.id)
        XCTAssertEqual(childrenIds, ["c-active"], "children 只含活跃子行动")
    }

    func test_watchTrashedOrdersByTrashedAtDescending() async throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "t-old", kind: .action, status: .trashed, trashedAt: 100)
        _ = try TestHelpers.seedItem(db, id: "t-new", kind: .action, status: .trashed, trashedAt: 200)

        let ids = try await TestHelpers.firstValue(of: db.watchTrashed()).map(\.id)
        XCTAssertEqual(ids, ["t-new", "t-old"])
    }

    func test_searchMatchesTitleAndNoteCaseInsensitivelyIncludingArchive() throws {
        let db = try TestHelpers.makeDatabase()
        let ts = TransitionService(database: db)
        let done = try db.createItem(kind: .action, title: "Passport Renewal", note: "RENEW by mail")
        _ = try ts.archive(try ts.complete(done.id).id)
        let trashedItem = try db.createItem(kind: .action, title: "renew old sofa")
        _ = try ts.trash(trashedItem.id)

        let hits = try db.searchItems("renew")
        XCTAssertFalse(hits.contains { $0.id == trashedItem.id }, "垃圾箱不进搜索结果")
        XCTAssertTrue(hits.contains { $0.id == done.id }, "归档参与搜索、大小写不敏感")
        XCTAssertEqual(try db.searchItems("by mail").map(\.id), [done.id], "正文命中")
    }

    func test_editFieldsStampsNewHlcAndSupportsExplicitNullClear() throws {
        let db = try TestHelpers.makeDatabase()
        let item = try db.createItem(kind: .action, title: "原标题", note: "旧备注")

        let updated = try db.editFields(item.id, title: .set("新标题"), scheduledAt: .set(12_345))
        XCTAssertEqual(updated.title, "新标题")
        XCTAssertEqual(updated.scheduledAt, 12_345)
        XCTAssertEqual(updated.note, "旧备注", "keep 不动列")
        XCTAssertGreaterThan(updated.hlc, item.hlc, "hlc 必须前进")

        let cleared = try db.editFields(item.id, note: .set(nil))
        XCTAssertNil(cleared.note, ".set(nil) 显式清空")
        XCTAssertGreaterThan(cleared.hlc, updated.hlc)
    }

    func test_purgeExpiredTrashHonorsCycleDaysAndLeavesTombstone() throws {
        let db = try TestHelpers.makeDatabase()
        let ts = TransitionService(database: db)
        let item = try db.createItem(kind: .someday, title: "旧的")
        _ = try ts.trash(item.id)
        let stale = AppDatabase.wallClockMillis() - 40 * 86_400_000
        try db.dbQueue.write { d in
            try d.execute(sql: "UPDATE task_items SET trashedAt = ? WHERE id = ?", arguments: [stale, item.id])
        }

        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 0), 0, "0 = 永不")
        XCTAssertEqual(try db.purgeExpiredTrash(cycleDays: 30), 1)
        XCTAssertNil(try db.item(item.id))
        XCTAssertEqual(try TestHelpers.queryStringAll(db, "SELECT recordID FROM tombstones WHERE recordType = 'task_item'"),
                       [item.id])
    }

    // MARK: - 标签 + 查询投影（feeds 取首值的局部 helper）

    private func firstTags(_ feed: TagsFeed) async throws -> [Tag] {
        var iterator = feed.makeAsyncIterator()
        guard let first = try await iterator.next() else {
            XCTFail("TagsFeed 未发射首值")
            return []
        }
        return first
    }

    private func firstTaskItem(_ feed: TaskItemFeed) async throws -> TaskItem? {
        var iterator = feed.makeAsyncIterator()
        guard let first = try await iterator.next() else {
            XCTFail("TaskItemFeed 未发射首值")
            return nil
        }
        return first
    }

    func test_searchFiltersByKind() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try db.createItem(kind: .action, title: "报告 v2")
        _ = try db.createItem(kind: .project, title: "报告系统")

        XCTAssertEqual(try db.searchItems("报告").count, 2, "无 kind 过滤全命中")
        let hits = try db.searchItems("报告", kind: .project)
        XCTAssertEqual(hits.map(\.kind), [.project], "类型筛选只剩项目")
    }

    func test_searchFiltersByTagIncludingViaParentAndEmptySetAlwaysEmpty() throws {
        let db = try TestHelpers.makeDatabase()
        let project = try db.createItem(kind: .project, title: "上线网站")
        let child = try db.createItem(kind: .action, title: "写上线公告", parentID: project.id)
        let direct = try db.createItem(kind: .action, title: "上线检查")
        _ = try db.createItem(kind: .action, title: "上线培训")
        try TestHelpers.seedTag(db, id: "launch", name: "发布")
        try TestHelpers.seedItemTag(db, itemID: project.id, tagID: "launch")
        try TestHelpers.seedItemTag(db, itemID: direct.id, tagID: "launch")

        let ids = Set(try db.searchItems("上线", tagIDs: ["launch"]).map(\.id))
        XCTAssertEqual(ids, Set([project.id, child.id, direct.id]), "命中 = 直接挂标签 ∪ 父项目挂标签")

        let combo = Set(try db.searchItems("上线", kind: .action, tagIDs: ["launch"]).map(\.id))
        XCTAssertEqual(combo, Set([child.id, direct.id]), "kind + 标签组合过滤")

        XCTAssertTrue(try db.searchItems("上线", tagIDs: []).isEmpty, "tagIDs 空集恒空")
    }

    func test_watchInboxFifoAndLifoOrdering() async throws {
        let db = try TestHelpers.makeDatabase()
        try TestHelpers.seedItem(db, id: "old", kind: .inbox, status: .inbox, updatedAt: 100)
        try TestHelpers.seedItem(db, id: "mid", kind: .inbox, status: .inbox, updatedAt: 200)
        try TestHelpers.seedItem(db, id: "new", kind: .inbox, status: .inbox, updatedAt: 300)

        let lifo = try await TestHelpers.firstValue(of: db.watchInbox()).map(\.id)
        XCTAssertEqual(lifo, ["new", "mid", "old"], "默认 LIFO：最新收集优先")
        let fifo = try await TestHelpers.firstValue(of: db.watchInbox(fifo: true)).map(\.id)
        XCTAssertEqual(fifo, ["old", "mid", "new"], "FIFO：最早收集优先")
    }

    func test_watchScheduleClosedRangeOrdersByScheduledAtAscending() async throws {
        let db = try TestHelpers.makeDatabase()
        try TestHelpers.seedItem(db, id: "before", kind: .action, status: .active, scheduledAt: 999)
        try TestHelpers.seedItem(db, id: "at-from", kind: .action, status: .active, scheduledAt: 1000)
        try TestHelpers.seedItem(db, id: "inside", kind: .action, status: .active, scheduledAt: 1500)
        try TestHelpers.seedItem(db, id: "at-to", kind: .action, status: .active, scheduledAt: 2000)
        try TestHelpers.seedItem(db, id: "after", kind: .action, status: .active, scheduledAt: 2001)
        try TestHelpers.seedItem(db, id: "no-time", kind: .action, status: .active)
        try TestHelpers.seedItem(db, id: "done", kind: .action, status: .completed, scheduledAt: 1200)
        try TestHelpers.seedItem(db, id: "inbox-item", kind: .inbox, status: .inbox, scheduledAt: 1200)

        let ids = try await TestHelpers.firstValue(of: db.watchSchedule(from: 1000, to: 2000)).map(\.id)
        XCTAssertEqual(ids, ["at-from", "inside", "at-to"], "闭区间含两端，仅活跃带日程行动，升序")
    }

    func test_archivedPagePaginatesAndCountsOnlyArchived() throws {
        let db = try TestHelpers.makeDatabase()
        for i in 1...5 {
            try TestHelpers.seedItem(db, id: "a\(i)", kind: .action, status: .archived, updatedAt: i * 100)
        }
        try TestHelpers.seedItem(db, id: "active", kind: .action, status: .active, updatedAt: 999)

        XCTAssertEqual(try db.archivedCount(), 5, "只数归档")
        XCTAssertEqual(try db.archivedPage(limit: 2).map(\.id), ["a5", "a4"], "第一页")
        XCTAssertEqual(try db.archivedPage(limit: 2, offset: 2).map(\.id), ["a3", "a2"], "翻页")
        XCTAssertEqual(try db.archivedPage(limit: 2, offset: 4).map(\.id), ["a1"], "末页尾段")
        XCTAssertTrue(try db.archivedPage(limit: 2, offset: 6).isEmpty, "越界空页")
    }

    func test_watchProjectsTaggedDirectMountOnly() async throws {
        let db = try TestHelpers.makeDatabase()
        let tagged = try db.createItem(kind: .project, title: "挂签项目")
        let child = try db.createItem(kind: .action, title: "子行动", parentID: tagged.id)
        _ = try db.createItem(kind: .project, title: "未挂项目")
        try TestHelpers.seedItem(db, id: "arch", kind: .project, status: .archived)
        try TestHelpers.seedTag(db, id: "work", name: "工作")
        try TestHelpers.seedItemTag(db, itemID: tagged.id, tagID: "work")
        try TestHelpers.seedItemTag(db, itemID: child.id, tagID: "work")
        try TestHelpers.seedItemTag(db, itemID: "arch", tagID: "work")

        let ids = try await TestHelpers.firstValue(of: db.watchProjectsTagged(["work"])).map(\.id)
        XCTAssertEqual(ids, [tagged.id], "直接挂载命中、无父级展开、排除归档")
        let empty = try await TestHelpers.firstValue(of: db.watchProjectsTagged([]))
        XCTAssertTrue(empty.isEmpty, "空集恒空")
    }

    func test_watchTagsOrdersGroupsFirstThenNameAscending() async throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        try TestHelpers.seedTag(db, id: "g-work", name: "工作", isGroup: true)
        try TestHelpers.seedTag(db, id: "t-home", name: "在家")
        try TestHelpers.seedTag(db, id: "t-energy", name: "精力充沛")
        try TestHelpers.seedTag(db, id: "t-dead", name: "已删")
        try service.deleteTag("t-dead")

        let ids = try await firstTags(db.watchTags()).map(\.id)
        XCTAssertEqual(ids, ["g-work", "t-home", "t-energy"], "组在前、名升序、tombstone 不出现")
    }

    func test_watchTagsForItemFiltersDeletedAndOrdersByName() async throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        let item = try db.createItem(kind: .action, title: "行动")
        try TestHelpers.seedTag(db, id: "t-b", name: "B标签")
        try TestHelpers.seedTag(db, id: "t-a", name: "A标签")
        try TestHelpers.seedTag(db, id: "t-dead", name: "C标签")
        try TestHelpers.seedItemTag(db, itemID: item.id, tagID: "t-b")
        try TestHelpers.seedItemTag(db, itemID: item.id, tagID: "t-a")
        try TestHelpers.seedItemTag(db, itemID: item.id, tagID: "t-dead")
        try service.deleteTag("t-dead")

        let names = try await firstTags(db.watchTagsForItem(item.id)).map(\.name)
        XCTAssertEqual(names, ["A标签", "B标签"], "只列存活挂载、名升序")
    }

    func test_watchTaskItemEmitsItemOrNilFirstValue() async throws {
        let db = try TestHelpers.makeDatabase()
        let item = try db.createItem(kind: .action, title: "详情")

        let seen = try await firstTaskItem(db.watchTaskItem(item.id))
        XCTAssertEqual(seen?.id, item.id)
        XCTAssertEqual(seen?.title, "详情")

        let missing = try await firstTaskItem(db.watchTaskItem("ghost"))
        XCTAssertNil(missing, "不存在时首值为 nil")
    }
}
