import GRDB

/// DDL 权威 = app/flutter/lib/db/tables.dart（drift 生成形状）；grdb_migrations 表由 GRDB 自管。
enum Schema {
    static var v1: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE "task_items" (
                    "id" TEXT NOT NULL PRIMARY KEY,
                    "kind" TEXT NOT NULL,
                    "title" TEXT NOT NULL,
                    "note" TEXT NULL,
                    "parentID" TEXT NULL,
                    "status" TEXT NOT NULL,
                    "scheduledAt" INTEGER NULL,
                    "estimatedMinutes" INTEGER NULL,
                    "recurrenceDays" INTEGER NULL,
                    "trashedAt" INTEGER NULL,
                    "ekEventIdentifier" TEXT NULL,
                    "hlc" TEXT NOT NULL,
                    "updatedAt" INTEGER NOT NULL,
                    FOREIGN KEY ("parentID") REFERENCES "task_items" ("id") ON DELETE SET NULL
                )
                """)
            try db.execute(sql: """
                CREATE TABLE "tags" (
                    "id" TEXT NOT NULL PRIMARY KEY,
                    "name" TEXT NOT NULL,
                    "isGroup" INTEGER NOT NULL,
                    "deleted" INTEGER NOT NULL DEFAULT 0,
                    "hlc" TEXT NOT NULL,
                    "updatedAt" INTEGER NOT NULL
                )
                """)
            try db.execute(sql: """
                CREATE TABLE "item_tags" (
                    "itemID" TEXT NOT NULL,
                    "tagID" TEXT NOT NULL,
                    "hlc" TEXT NOT NULL,
                    "updatedAt" INTEGER NOT NULL,
                    PRIMARY KEY ("itemID", "tagID")
                )
                """)
            try db.execute(sql: """
                CREATE TABLE "tombstones" (
                    "recordType" TEXT NOT NULL,
                    "recordID" TEXT NOT NULL,
                    "hlc" TEXT NOT NULL,
                    "deletedAt" INTEGER NOT NULL,
                    PRIMARY KEY ("recordType", "recordID")
                )
                """)
            try db.execute(sql: """
                CREATE TABLE "sync_peers" (
                    "peerID" TEXT NOT NULL PRIMARY KEY,
                    "displayName" TEXT NULL,
                    "platform" TEXT NULL,
                    "lastSyncHLC" TEXT NULL,
                    "lastSyncAt" INTEGER NULL
                )
                """)
            try db.execute(sql: """
                CREATE TABLE "sync_log" (
                    "seq" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
                    "at" INTEGER NOT NULL,
                    "direction" TEXT NOT NULL,
                    "peerID" TEXT NULL,
                    "recordType" TEXT NOT NULL,
                    "recordID" TEXT NOT NULL,
                    "action" TEXT NOT NULL,
                    "detail" TEXT NULL
                )
                """)
            try db.execute(sql: """
                CREATE TABLE "local_meta" (
                    "key" TEXT NOT NULL PRIMARY KEY,
                    "value" TEXT NOT NULL
                )
                """)
        }
        return migrator
    }

    static var migrator: DatabaseMigrator {
        var migrator = v1
        migrator.registerMigration("v2") { db in
            try db.execute(sql: "ALTER TABLE \"tags\" ADD COLUMN \"parentID\" TEXT")
        }
        return migrator
    }
}
