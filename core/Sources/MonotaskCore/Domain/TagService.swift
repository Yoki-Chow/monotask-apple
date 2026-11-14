import Foundation
import GRDB

/// 标签单点写入口（tags.md）：建组 / 建标签 / 重命名 / tombstone 删除 / 挂载守卫。
/// 与 TransitionService 平级：kind/status 迁移走那边，标签数据变更走这边。
/// 每次写都打 hlc + updatedAt（contracts/schema.md 改数据必打标）。
public final class TagService {
    private let database: AppDatabase
    private let nowMillis: () -> Int

    public init(database: AppDatabase, nowMillis: @escaping () -> Int = AppDatabase.wallClockMillis) {
        self.database = database
        self.nowMillis = nowMillis
    }

    /// 建标签；isGroup = true 建组。parentID 非空时必须指向存活的组（两级封顶）。
    public func createTag(name: String, parentID: String? = nil, isGroup: Bool = false) throws -> Tag {
        try database.dbQueue.write { db in
            if isGroup && parentID != nil {
                throw MonotaskError.groupCannotHaveParent
            }
            if let parentID {
                guard let parent = try self.tag(db, parentID), parent.isGroup, !parent.deleted else {
                    throw MonotaskError.tagParentNotAliveGroup(id: parentID)
                }
            }
            let id = UUID().uuidString.lowercased()
            let stamp = try self.stamp()
            try db.execute(
                sql: """
                INSERT INTO "tags" ("id", "name", "parentID", "isGroup", "deleted", "hlc", "updatedAt")
                VALUES (?, ?, ?, ?, 0, ?, ?)
                """,
                arguments: [id, name, parentID, isGroup, stamp.hlc, stamp.updatedAt])
            return try self.reload(db, id)
        }
    }

    public func renameTag(_ id: String, to name: String) throws -> Tag {
        try database.dbQueue.write { db in
            guard try self.tag(db, id) != nil else {
                throw MonotaskError.tagNotFound(id: id)
            }
            let stamp = try self.stamp()
            try db.execute(
                sql: "UPDATE \"tags\" SET \"name\" = ?, \"hlc\" = ?, \"updatedAt\" = ? WHERE \"id\" = ?",
                arguments: [name, stamp.hlc, stamp.updatedAt, id])
            return try self.reload(db, id)
        }
    }

    /// 删除 = tombstone（deleted 置位随同步报文传播），不动物理行、不动挂载。
    public func deleteTag(_ id: String) throws {
        try database.dbQueue.write { db in
            let stamp = try self.stamp()
            try db.execute(
                sql: "UPDATE \"tags\" SET \"deleted\" = 1, \"hlc\" = ?, \"updatedAt\" = ? WHERE \"id\" = ?",
                arguments: [stamp.hlc, stamp.updatedAt, id])
        }
    }

    /// 挂载：仅行动与项目可挂（tags.md 适用范围），标签须存活，幂等。
    public func attachTags(_ itemID: String, _ tagIDs: [String]) throws {
        try database.dbQueue.write { db in
            guard !tagIDs.isEmpty else { return }
            guard let item = try TaskItem.fetchOne(db, sql: "SELECT * FROM \"task_items\" WHERE \"id\" = ?", arguments: [itemID]) else {
                throw MonotaskError.itemNotFound(id: itemID)
            }
            guard item.kind == .action || item.kind == .project else {
                throw MonotaskError.tagsNotAllowedForKind(kind: item.kind)
            }
            for tagID in tagIDs {
                guard let tag = try self.tag(db, tagID), !tag.deleted else {
                    throw MonotaskError.tagNotFound(id: tagID)
                }
            }
            let updatedAt = self.nowMillis()
            for tagID in Set(tagIDs) {
                let stamp = try self.stamp()
                try db.execute(
                    sql: "INSERT OR IGNORE INTO \"item_tags\" (\"itemID\", \"tagID\", \"hlc\", \"updatedAt\") VALUES (?, ?, ?, ?)",
                    arguments: [itemID, tagID, stamp.hlc, updatedAt])
            }
        }
    }

    /// 卸载 = 纯 DELETE（对齐 Flutter：无 hlc 打标，行即消失）。
    public func detachTag(_ itemID: String, _ tagID: String) throws {
        try database.dbQueue.write { db in
            try db.execute(
                sql: "DELETE FROM \"item_tags\" WHERE \"itemID\" = ? AND \"tagID\" = ?",
                arguments: [itemID, tagID])
        }
    }

    /// 筛选语义解析（tags.md filtering）：
    /// 组 = {自身} ∪ 存活子标签；普通标签 = {自身}；已删除 / 不存在 = 空。
    public func filterTagIDs(_ tagID: String) throws -> Set<String> {
        try database.dbQueue.read { db in
            guard let tag = try self.tag(db, tagID), !tag.deleted else { return [] }
            guard tag.isGroup else { return [tag.id] }
            let children = try Tag.fetchAll(
                db, sql: "SELECT * FROM \"tags\" WHERE \"parentID\" = ? AND \"deleted\" = 0",
                arguments: [tag.id])
            return Set([tag.id] + children.map(\.id))
        }
    }

    /// 展示记法：组内子标签 #组/标签，未分组与孤儿（组已删）只写名（tags.md）。
    public func displayPath(_ tagID: String) throws -> String {
        try database.dbQueue.read { db in
            guard let tag = try self.tag(db, tagID) else {
                throw MonotaskError.tagNotFound(id: tagID)
            }
            guard let parentID = tag.parentID,
                  let parent = try self.tag(db, parentID),
                  !parent.deleted else {
                return "#\(tag.name)"
            }
            return "#\(parent.name)/\(tag.name)"
        }
    }

    private func tag(_ db: Database, _ id: String) throws -> Tag? {
        try Tag.fetchOne(db, sql: "SELECT * FROM \"tags\" WHERE \"id\" = ?", arguments: [id])
    }

    private func reload(_ db: Database, _ id: String) throws -> Tag {
        guard let tag = try self.tag(db, id) else {
            throw MonotaskError.tagNotFound(id: id)
        }
        return tag
    }

    private func stamp() throws -> (hlc: String, updatedAt: Int) {
        (try database.hlcClock.tick().value, nowMillis())
    }
}
