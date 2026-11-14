import GRDB

/// 盒子是 kind × status 的投影，不是独立容器；ORDER BY 与 Flutter app_database.dart 逐条对齐。
extension AppDatabase {
    func observe(_ fetch: @escaping (Database) throws -> [TaskItem]) -> ItemsFeed {
        ItemsFeed(source: ValueObservation.tracking(fetch).values(in: dbQueue))
    }

    public func watchInbox(fifo: Bool = false) -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "kind" = 'inbox' AND "status" = 'inbox'
                ORDER BY "updatedAt" \(fifo ? "ASC" : "DESC"), "id"
                """)
        }
    }

    public func watchActions() -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "kind" = 'action' AND "status" = 'active'
                ORDER BY "scheduledAt" IS NULL, "scheduledAt", "updatedAt" DESC
                """)
        }
    }

    public func watchWaiting() -> ItemsFeed {
        watchKind(.waiting)
    }

    public func watchSomeday() -> ItemsFeed {
        watchKind(.someday)
    }

    public func watchReference() -> ItemsFeed {
        watchKind(.reference)
    }

    private func watchKind(_ kind: Kind) -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "kind" = ? AND "status" = 'active'
                ORDER BY "updatedAt" DESC
                """, arguments: [kind])
        }
    }

    public func watchProjects() -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "kind" = 'project' AND "status" NOT IN ('archived', 'trashed')
                ORDER BY "updatedAt" DESC
                """)
        }
    }

    public func watchChildren(projectID: String) -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "parentID" = ? AND "kind" = 'action' AND "status" = 'active'
                ORDER BY "updatedAt" DESC
                """, arguments: [projectID])
        }
    }

    public func watchArchived() -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "status" = 'archived'
                ORDER BY "updatedAt" DESC
                """)
        }
    }

    public func watchTrashed() -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "status" = 'trashed'
                ORDER BY "trashedAt" DESC
                """)
        }
    }

    /// 命中 = 直接挂标签 ∪ 父项目挂标签；空集恒空。
    public func watchActionsTagged(_ tagIDs: Set<String>) -> ItemsFeed {
        observe { db in
            guard !tagIDs.isEmpty else { return [] }
            let ids = Array(tagIDs)
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            return try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items" AS t
                WHERE t."kind" = 'action' AND t."status" = 'active'
                  AND (EXISTS (SELECT 1 FROM "item_tags" WHERE "itemID" = t."id" AND "tagID" IN (\(placeholders)))
                    OR EXISTS (SELECT 1 FROM "item_tags" WHERE "itemID" = t."parentID" AND "tagID" IN (\(placeholders))))
                ORDER BY t."scheduledAt" IS NULL, t."scheduledAt", t."updatedAt" DESC
                """, arguments: StatementArguments(ids + ids))
        }
    }

    /// 标题+正文命中、大小写不敏感（SQL lower 为 ASCII 语义，与 Flutter drift lower() 一致）、含归档不含垃圾箱。
    /// kind 过滤直加 WHERE；tag 过滤 = 直接挂标签 ∪ 父项目挂标签（与 watchActionsTagged 语义一致）；tagIDs 空集恒空。
    public func searchItems(_ query: String, kind: Kind? = nil, tagIDs: Set<String>? = nil) throws -> [TaskItem] {
        if let tagIDs, tagIDs.isEmpty { return [] }
        let pattern = "%\(query.lowercased())%"
        return try dbQueue.read { db in
            var sql = """
                SELECT * FROM "task_items" AS t
                WHERE t."status" NOT IN ('trashed')
                  AND (lower(t."title") LIKE ? OR lower(t."note") LIKE ?)
                """
            var bindings: [any DatabaseValueConvertible] = [pattern, pattern]
            if let kind {
                sql += " AND t.\"kind\" = ?"
                bindings.append(kind)
            }
            if let tagIDs {
                let ids = Array(tagIDs)
                let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
                sql += """
                  AND (EXISTS (SELECT 1 FROM "item_tags" WHERE "itemID" = t."id" AND "tagID" IN (\(placeholders)))
                    OR EXISTS (SELECT 1 FROM "item_tags" WHERE "itemID" = t."parentID" AND "tagID" IN (\(placeholders))))
                """
                bindings.append(contentsOf: ids)
                bindings.append(contentsOf: ids)
            }
            sql += " ORDER BY t.\"updatedAt\" DESC"
            return try TaskItem.fetchAll(db, sql: sql, arguments: StatementArguments(bindings))
        }
    }

    // —— 标签投影（写入口在 TagService）——

    /// 存活标签全量：组在前、名升序（Flutter watchTags 同序）。
    public func watchTags() -> TagsFeed {
        observeTags { db in
            try Tag.fetchAll(db, sql: """
                SELECT * FROM "tags"
                WHERE "deleted" = 0
                ORDER BY "isGroup" DESC, "name" ASC
                """)
        }
    }

    /// 条目当前挂载的存活标签；Flutter 未排序，这里加确定性排序（name ASC），语义不变。
    public func watchTagsForItem(_ itemID: String) -> TagsFeed {
        observeTags { db in
            try Tag.fetchAll(db, sql: """
                SELECT t.* FROM "tags" AS t
                JOIN "item_tags" AS it ON it."tagID" = t."id"
                WHERE it."itemID" = ? AND t."deleted" = 0
                ORDER BY t."name" ASC
                """, arguments: [itemID])
        }
    }

    /// 按标签筛选项目：直接挂载命中（项目无父级展开），排除 archived/trashed；空集恒空。
    public func watchProjectsTagged(_ tagIDs: Set<String>) -> ItemsFeed {
        observe { db in
            guard !tagIDs.isEmpty else { return [] }
            let ids = Array(tagIDs)
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            return try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items" AS t
                WHERE t."kind" = 'project' AND t."status" NOT IN ('archived', 'trashed')
                  AND EXISTS (SELECT 1 FROM "item_tags" WHERE "itemID" = t."id" AND "tagID" IN (\(placeholders)))
                ORDER BY t."updatedAt" DESC
                """, arguments: StatementArguments(ids))
        }
    }

    /// 详情面板单条监听：不存在时发射 nil。
    public func watchTaskItem(_ id: String) -> TaskItemFeed {
        observeTaskItem { db in
            try TaskItem.fetchOne(db, sql: "SELECT * FROM \"task_items\" WHERE \"id\" = ?", arguments: [id])
        }
    }

    /// 日程是投影不是实体（contracts/schema.md）：kind=action、active、scheduledAt 落在 [from, to] 闭区间。
    public func watchSchedule(from: Int, to: Int) -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "kind" = 'action' AND "status" = 'active'
                  AND "scheduledAt" BETWEEN ? AND ?
                ORDER BY "scheduledAt", "id"
                """, arguments: [from, to])
        }
    }

    // —— 归档懒加载（archive.md）：LIMIT/OFFSET 分页，不内存全量过滤 ——

    public func archivedPage(limit: Int, offset: Int = 0) throws -> [TaskItem] {
        try dbQueue.read { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "status" = 'archived'
                ORDER BY "updatedAt" DESC
                LIMIT ? OFFSET ?
                """, arguments: [limit, offset])
        }
    }

    public func archivedCount() throws -> Int {
        try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"task_items\" WHERE \"status\" = 'archived'") ?? 0
        }
    }
}
