import GRDB

/// 盒子是 kind × status 的投影，不是独立容器；ORDER BY 与 Flutter app_database.dart 逐条对齐。
extension AppDatabase {
    func observe(_ fetch: @escaping (Database) throws -> [TaskItem]) -> ItemsFeed {
        ItemsFeed(source: ValueObservation.tracking(fetch).values(in: dbQueue))
    }

    public func watchInbox() -> ItemsFeed {
        observe { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "kind" = 'inbox' AND "status" = 'inbox'
                ORDER BY "updatedAt" DESC, "id"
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
    public func searchItems(_ query: String) throws -> [TaskItem] {
        let pattern = "%\(query.lowercased())%"
        return try dbQueue.read { db in
            try TaskItem.fetchAll(db, sql: """
                SELECT * FROM "task_items"
                WHERE "status" NOT IN ('trashed')
                  AND (lower("title") LIKE ? OR lower("note") LIKE ?)
                ORDER BY "updatedAt" DESC
                """, arguments: [pattern, pattern])
        }
    }
}
