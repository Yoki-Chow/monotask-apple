import GRDB
import XCTest
@testable import MonotaskCore

final class TagServiceTests: XCTestCase {
    private func firstValue(of feed: TagsFeed) async throws -> [Tag] {
        var iterator = feed.makeAsyncIterator()
        guard let first = try await iterator.next() else {
            XCTFail("TagsFeed 未发射首值")
            return []
        }
        return first
    }

    func test_createGroupAndChildTagFormsTwoLevels() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)

        let group = try service.createTag(name: "工作", isGroup: true)
        let child = try service.createTag(name: "深排", parentID: group.id)

        XCTAssertTrue(group.isGroup, "组本质是 isGroup = true 的 tag")
        XCTAssertNil(group.parentID)
        XCTAssertFalse(child.isGroup)
        XCTAssertEqual(child.parentID, group.id, "子标签指向所属组")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT name FROM tags WHERE id = ?", arguments: [child.id]), "深排")
        XCTAssertFalse(child.hlc.isEmpty, "落库必打 hlc")

        XCTAssertEqual(try service.displayPath(child.id), "#工作/深排")
        XCTAssertEqual(try service.displayPath(group.id), "#工作")
    }

    func test_groupCannotHaveParent() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        let group = try service.createTag(name: "组", isGroup: true)

        XCTAssertThrowsError(try service.createTag(name: "嵌套", parentID: group.id, isGroup: true)) { error in
            XCTAssertEqual(error as? MonotaskError, .groupCannotHaveParent, "组不可入组：两级封顶")
        }
    }

    func test_parentMustBeAliveGroup() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)

        try TestHelpers.seedTag(db, id: "plain", name: "普通")
        XCTAssertThrowsError(try service.createTag(name: "子", parentID: "plain")) { error in
            XCTAssertEqual(error as? MonotaskError, .tagParentNotAliveGroup(id: "plain"), "父必须是组")
        }

        try TestHelpers.seedTag(db, id: "dead-group", name: "死组", isGroup: true)
        try service.deleteTag("dead-group")
        XCTAssertThrowsError(try service.createTag(name: "子", parentID: "dead-group")) { error in
            XCTAssertEqual(error as? MonotaskError, .tagParentNotAliveGroup(id: "dead-group"), "父必须存活")
        }

        XCTAssertThrowsError(try service.createTag(name: "子", parentID: "ghost")) { error in
            XCTAssertEqual(error as? MonotaskError, .tagParentNotAliveGroup(id: "ghost"), "父必须存在")
        }
    }

    func test_renamePropagatesToMountedItemProjection() async throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        let tag = try service.createTag(name: "在家")
        let item = try db.createItem(kind: .action, title: "整理书桌")
        try service.attachTags(item.id, [tag.id])

        var names = try await firstValue(of: db.watchTagsForItem(item.id)).map(\.name)
        XCTAssertEqual(names, ["在家"])

        let renamed = try service.renameTag(tag.id, to: "宅家")
        XCTAssertEqual(renamed.name, "宅家")
        XCTAssertGreaterThan(renamed.hlc, tag.hlc, "改名必打新 hlc")
        XCTAssertEqual(try TestHelpers.queryString(db, "SELECT name FROM tags WHERE id = ?", arguments: [tag.id]), "宅家")

        names = try await firstValue(of: db.watchTagsForItem(item.id)).map(\.name)
        XCTAssertEqual(names, ["宅家"], "重命名后挂载条目随新名（tags.md 判据 6）")

        XCTAssertThrowsError(try service.renameTag("ghost", to: "x")) { error in
            XCTAssertEqual(error as? MonotaskError, .tagNotFound(id: "ghost"))
        }
    }

    func test_deleteIsTombstoneKeepsRowAndMounts() async throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        let tag = try service.createTag(name: "临时")
        let item = try db.createItem(kind: .action, title: "条目")
        try service.attachTags(item.id, [tag.id])

        try service.deleteTag(tag.id)
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT deleted FROM tags WHERE id = ?", arguments: [tag.id]), 1, "物理行仍在")
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM item_tags WHERE itemID = ?", arguments: [item.id]), 1, "挂载不动（tombstone 语义）")

        XCTAssertThrowsError(try service.attachTags(item.id, [tag.id])) { error in
            XCTAssertEqual(error as? MonotaskError, .tagNotFound(id: tag.id), "删除后 attachTags 拒绝")
        }
        let visibleIds = try await firstValue(of: db.watchTags()).map(\.id)
        XCTAssertFalse(visibleIds.contains(tag.id), "watchTags 不再出现")
        let mounted = try await firstValue(of: db.watchTagsForItem(item.id))
        XCTAssertTrue(mounted.isEmpty, "挂载视图过滤已删标签")
    }

    func test_attachOnlyAllowedForActionAndProjectKinds() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        try TestHelpers.seedTag(db, id: "t", name: "标签")

        for kind in [Kind.inbox, .someday, .reference, .waiting] {
            let item = try TestHelpers.seedItem(db, id: "k-\(kind.rawValue)", kind: kind,
                                                status: kind == .inbox ? .inbox : .active)
            XCTAssertThrowsError(try service.attachTags(item.id, ["t"])) { error in
                XCTAssertEqual(error as? MonotaskError, .tagsNotAllowedForKind(kind: kind), "\(kind) 不可挂标签")
            }
        }

        let action = try db.createItem(kind: .action, title: "行动")
        let project = try db.createItem(kind: .project, title: "项目")
        XCTAssertNoThrow(try service.attachTags(action.id, ["t"]))
        XCTAssertNoThrow(try service.attachTags(project.id, ["t"]))

        XCTAssertThrowsError(try service.attachTags("ghost", ["t"])) { error in
            XCTAssertEqual(error as? MonotaskError, .itemNotFound(id: "ghost"), "条目不存在")
        }
    }

    func test_attachIsIdempotentAndDeduplicated() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        try TestHelpers.seedTag(db, id: "a", name: "A")
        try TestHelpers.seedTag(db, id: "b", name: "B")
        let item = try db.createItem(kind: .action, title: "行动")

        try service.attachTags(item.id, ["a", "b", "a"])
        XCTAssertNoThrow(try service.attachTags(item.id, ["a"]), "重复 attach 不报错")
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM item_tags WHERE itemID = ?", arguments: [item.id]), 2, "去重后不重复落库")

        XCTAssertNoThrow(try service.attachTags(item.id, []), "空数组直接返回")

        try TestHelpers.seedTag(db, id: "dead", name: "死")
        try service.deleteTag("dead")
        XCTAssertThrowsError(try service.attachTags(item.id, ["dead"]), "已删标签拒绝挂载")
    }

    func test_detachRemovesSingleMountRow() async throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        try TestHelpers.seedTag(db, id: "a", name: "A")
        try TestHelpers.seedTag(db, id: "b", name: "B")
        let item = try db.createItem(kind: .action, title: "行动")
        try service.attachTags(item.id, ["a", "b"])

        try service.detachTag(item.id, "a")
        XCTAssertEqual(try TestHelpers.queryInt(db, "SELECT COUNT(*) FROM item_tags WHERE itemID = ?", arguments: [item.id]), 1, "纯 DELETE，行即消失")
        let names = try await firstValue(of: db.watchTagsForItem(item.id)).map(\.name)
        XCTAssertEqual(names, ["B"])
    }

    func test_filterTagIDsExpandsGroupUnionAliveChildren() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        let group = try service.createTag(name: "工作", isGroup: true)
        let aliveChild = try service.createTag(name: "深排", parentID: group.id)
        let deadChild = try service.createTag(name: "废弃", parentID: group.id)
        try service.deleteTag(deadChild.id)
        let plain = try service.createTag(name: "在家")

        XCTAssertEqual(try service.filterTagIDs(group.id), Set([group.id, aliveChild.id]), "组 ∪ 存活子标签")
        XCTAssertEqual(try service.filterTagIDs(plain.id), Set([plain.id]), "普通标签只含自身")
        XCTAssertEqual(try service.filterTagIDs(deadChild.id), [] as Set<String>, "已删标签筛选无结果")
        XCTAssertEqual(try service.filterTagIDs("ghost"), [] as Set<String>, "不存在标签筛选无结果")
    }

    func test_displayPathFullAndOrphanShortNotation() throws {
        let db = try TestHelpers.makeDatabase()
        let service = TagService(database: db)
        let group = try service.createTag(name: "工作", isGroup: true)
        let child = try service.createTag(name: "深排", parentID: group.id)
        let standalone = try service.createTag(name: "在家")

        XCTAssertEqual(try service.displayPath(child.id), "#工作/深排", "组内子标签全路径记法")
        XCTAssertEqual(try service.displayPath(standalone.id), "#在家", "未分组只写名")

        try service.deleteTag(group.id)
        XCTAssertEqual(try service.displayPath(child.id), "#深排", "父组已删 → 孤儿短路径")

        try TestHelpers.seedTag(db, id: "dangling", name: "野", parentID: "ghost-parent")
        XCTAssertEqual(try service.displayPath("dangling"), "#野", "父组缺失 → 只写名")

        XCTAssertThrowsError(try service.displayPath("ghost")) { error in
            XCTAssertEqual(error as? MonotaskError, .tagNotFound(id: "ghost"))
        }
    }
}
