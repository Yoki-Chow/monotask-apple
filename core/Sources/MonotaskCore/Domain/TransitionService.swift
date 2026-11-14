import Foundation
import GRDB

/// 状态迁移单点收敛（contracts/schema.md）：每个方法一个写事务，守卫失败整体回滚。
public final class TransitionService {
    private let database: AppDatabase
    private let nowMillis: () -> Int

    public init(database: AppDatabase, nowMillis: @escaping () -> Int = AppDatabase.wallClockMillis) {
        self.database = database
        self.nowMillis = nowMillis
    }

    public func classify(_ id: String, to target: ClassifyTarget) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            guard item.kind == .inbox, item.status == .inbox else {
                throw MonotaskError.illegalTransition(method: "classify", kind: item.kind, status: item.status)
            }

            switch target {
            case .toAction(let scheduledAt):
                try self.patch(db, id, kind: .set(.action), status: .set(.active),
                               scheduledAt: Self.nullableOrAbsent(scheduledAt))
            case .toProjectAction(let projectID, let scheduledAt):
                let project = try self.reload(db, projectID)
                guard project.kind == .project else {
                    throw MonotaskError.targetNotProject(id: projectID)
                }
                try self.patch(db, id, kind: .set(.action), status: .set(.active), parentID: .set(projectID),
                               scheduledAt: Self.nullableOrAbsent(scheduledAt))
            case .toWaiting:
                try self.patch(db, id, kind: .set(.waiting), status: .set(.active))
            case .toSomeday:
                try self.patch(db, id, kind: .set(.someday), status: .set(.active))
            case .toReference:
                try self.patch(db, id, kind: .set(.reference), status: .set(.active))
            case .toNewProject:
                try self.patch(db, id, kind: .set(.project), status: .set(.active))
            case .toTrash:
                try self.patch(db, id, status: .set(.trashed), trashedAt: .set(self.nowMillis()))
            }
            return try self.reload(db, id)
        }
    }

    /// 引导「立即执行 → 完成」：归类 + 完成同事务一次过卡（judge.md Gotchas：判断里唯一
    /// 一次过卡改两次状态的路径）。inbox 卡无 recurrenceDays，不走周期派生；完成停在
    /// completed 不接自动归档；撤回依赖 toInbox 放行的 completed（从已完成直达收件箱）。
    /// projectID 非 nil = 挂为该项目的已完成子行动（不能新建项目，judge.md）。
    public func classifyAndComplete(_ id: String, projectID: String? = nil) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            guard item.kind == .inbox, item.status == .inbox else {
                throw MonotaskError.illegalTransition(method: "classifyAndComplete", kind: item.kind, status: item.status)
            }
            if let projectID {
                let project = try self.reload(db, projectID)
                guard project.kind == .project else {
                    throw MonotaskError.targetNotProject(id: projectID)
                }
            }
            try self.patch(db, id, kind: .set(.action), status: .set(.completed),
                           parentID: projectID == nil ? .keep : .set(projectID))
            return try self.reload(db, id)
        }
    }

    /// 回炉 / 撤回共用端点；项目回炉时子行动挂载一并脱离。
    /// completed 放行：撤回「立即执行」的卡从已完成直达收件箱，不经过活跃行动（schema.md「撤回上一张」）。
    public func toInbox(_ id: String) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            guard item.status == .active || item.status == .trashed || item.status == .completed else {
                throw MonotaskError.illegalTransition(method: "toInbox", kind: item.kind, status: item.status)
            }
            try self.patch(db, id, kind: .set(.inbox), status: .set(.inbox),
                           parentID: .set(nil), scheduledAt: .set(nil), trashedAt: .set(nil))
            if item.kind == .project {
                let stamp = try self.stamp()
                try db.execute(
                    sql: "UPDATE \"task_items\" SET \"parentID\" = NULL, \"hlc\" = ?, \"updatedAt\" = ? WHERE \"parentID\" = ?",
                    arguments: [stamp.hlc, stamp.updatedAt, id])
            }
            return try self.reload(db, id)
        }
    }

    /// 返回旧实例终态；周期条目在同一事务内派生新实例并复制标签。
    public func complete(_ id: String) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            guard item.status == .active else {
                throw MonotaskError.illegalTransition(method: "complete", kind: item.kind, status: item.status)
            }

            let isRecurring = item.recurrenceDays != nil
            try self.patch(db, id, status: .set(isRecurring ? .archived : .completed))

            if let recurrenceDays = item.recurrenceDays {
                let completion = self.nowMillis()
                let newId = UUID().uuidString.lowercased()
                let newStamp = try self.stamp()
                try db.execute(
                    sql: """
                    INSERT INTO "task_items" ("id", "kind", "title", "note", "parentID", "status", "scheduledAt", "estimatedMinutes", "recurrenceDays", "hlc", "updatedAt")
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [newId, Kind.action, item.title, item.note, item.parentID, Status.active,
                                completion + recurrenceDays * 86_400_000, item.estimatedMinutes,
                                item.recurrenceDays, newStamp.hlc, newStamp.updatedAt])
                let tagStamp = try self.stamp()
                try db.execute(
                    sql: """
                    INSERT INTO "item_tags" ("itemID", "tagID", "hlc", "updatedAt")
                    SELECT ?, "tagID", ?, ? FROM "item_tags" WHERE "itemID" = ?
                    """,
                    arguments: [newId, tagStamp.hlc, tagStamp.updatedAt, id])
            }
            return try self.reload(db, id)
        }
    }

    /// 完成后按设置归档方式编排（actions.md / settings.md）：archiveMode != 'manual'
    /// （含未设置，默认自动）时 completed 直达 archived；manual 停在 completed；
    /// 循环旧实例 complete 后已直达 archived，天然不受该策略影响，不再重复归档。
    public func completeApplyingArchivePolicy(_ id: String) throws -> TaskItem {
        let done = try complete(id)
        guard done.status == .completed else { return done }
        let mode = try database.dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT \"value\" FROM \"local_meta\" WHERE \"key\" = 'archiveMode'")
        }
        if mode != "manual" {
            return try archive(id)
        }
        return done
    }

    public func archive(_ id: String) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            guard item.status == .completed else {
                throw MonotaskError.illegalTransition(method: "archive", kind: item.kind, status: item.status)
            }
            try self.patch(db, id, status: .set(.archived))
            return try self.reload(db, id)
        }
    }

    public func restore(_ id: String) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            guard item.status == .archived else {
                throw MonotaskError.illegalTransition(method: "restore", kind: item.kind, status: item.status)
            }
            try self.patch(db, id, status: .set(.active))
            return try self.reload(db, id)
        }
    }

    public func trash(_ id: String) throws -> TaskItem {
        try database.dbQueue.write { db in
            let item = try self.reload(db, id)
            if item.status == .archived {
                throw MonotaskError.illegalTransition(method: "trash", kind: item.kind, status: item.status)
            }
            if item.status == .trashed {
                return item
            }
            try self.patch(db, id, status: .set(.trashed), trashedAt: .set(self.nowMillis()))
            return try self.reload(db, id)
        }
    }

    /// 对齐 Flutter _nullableOrAbsent：nil = absent = keep，非 nil = set。
    private static func nullableOrAbsent(_ millis: Int?) -> Field<Int?> {
        millis.map { Field<Int?>.set($0) } ?? .keep
    }

    private func reload(_ db: Database, _ id: String) throws -> TaskItem {
        guard let item = try TaskItem.fetchOne(db, sql: "SELECT * FROM \"task_items\" WHERE \"id\" = ?", arguments: [id]) else {
            throw MonotaskError.itemNotFound(id: id)
        }
        return item
    }

    private func stamp() throws -> (hlc: String, updatedAt: Int) {
        (try database.hlcClock.tick().value, nowMillis())
    }

    private func patch(_ db: Database, _ id: String,
                       kind: Field<Kind> = .keep,
                       status: Field<Status> = .keep,
                       parentID: Field<String?> = .keep,
                       scheduledAt: Field<Int?> = .keep,
                       trashedAt: Field<Int?> = .keep) throws {
        let stamp = try self.stamp()
        var assignments: [(String, DatabaseValue)] = []
        if case .set(let value) = kind { assignments.append(("kind", value.databaseValue)) }
        if case .set(let value) = status { assignments.append(("status", value.databaseValue)) }
        if case .set(let value) = parentID { assignments.append(("parentID", value.databaseValue)) }
        if case .set(let value) = scheduledAt { assignments.append(("scheduledAt", value.databaseValue)) }
        if case .set(let value) = trashedAt { assignments.append(("trashedAt", value.databaseValue)) }
        assignments.append(("hlc", stamp.hlc.databaseValue))
        assignments.append(("updatedAt", stamp.updatedAt.databaseValue))
        var arguments = assignments.map(\.1)
        arguments.append(id.databaseValue)
        let sql = "UPDATE \"task_items\" SET "
            + assignments.map { "\"\($0.0)\" = ?" }.joined(separator: ", ")
            + " WHERE \"id\" = ?"
        try db.execute(sql: sql, arguments: StatementArguments(arguments))
    }
}
