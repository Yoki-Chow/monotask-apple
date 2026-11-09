import GRDB

/// kind：事务归属，六值。rawValue 即落库 TEXT 值，与 contracts/schema.md 共用拼写。
public enum Kind: String, Codable, Sendable, DatabaseValueConvertible {
    case inbox, project, action, someday, waiting, reference

    public var databaseStorageValue: DatabaseValue { rawValue.databaseStorageValue }

    public static func fromDatabaseValue(_ dbValue: DatabaseValue) -> Kind? {
        guard let raw = String.fromDatabaseValue(dbValue) else { return nil }
        return Kind(rawValue: raw)
    }
}

/// status：生命周期，五值。垃圾箱 = trashed，无独立 isDeleted。
public enum Status: String, Codable, Sendable, DatabaseValueConvertible {
    case inbox, active, completed, archived, trashed

    public var databaseStorageValue: DatabaseValue { rawValue.databaseStorageValue }

    public static func fromDatabaseValue(_ dbValue: DatabaseValue) -> Status? {
        guard let raw = String.fromDatabaseValue(dbValue) else { return nil }
        return Status(rawValue: raw)
    }
}
