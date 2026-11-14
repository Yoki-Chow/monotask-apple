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
}
