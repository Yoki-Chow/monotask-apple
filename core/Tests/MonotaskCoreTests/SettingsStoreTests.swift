import XCTest
@testable import MonotaskCore

/// SettingsStore（settings.md 全表 + collect / judge 持久化键）：
/// 键名与默认值逐字对齐 Flutter meta。
final class SettingsStoreTests: XCTestCase {
    func test_emptyDatabaseReturnsAllDefaults() throws {
        let db = try TestHelpers.makeDatabase()
        let settings = SettingsStore(database: db)

        XCTAssertEqual(try settings.themeMode(), .system, "themeMode 默认跟随系统")
        XCTAssertFalse(try settings.continuousCapture(), "continuousCapture 默认关")
        XCTAssertFalse(try settings.reliefExit(), "reliefExit 默认关")
        XCTAssertEqual(try settings.trashCycleDays(), 30, "trashCycleDays 默认 30 天")
        XCTAssertEqual(try settings.archiveMode(), .auto, "archiveMode 默认自动归档")
        XCTAssertEqual(try settings.reviewCycle(), .weekly, "reviewCycle 默认每周")
        XCTAssertFalse(try settings.reviewNotify(), "reviewNotify 默认关")
        XCTAssertTrue(try settings.autoExport(), "autoExport 默认开（键未落库）")
        XCTAssertNil(try settings.exportDir(), "exportDir 默认未配置")
        XCTAssertNil(try settings.lastExportDay(), "lastExportDay 默认未打标")
        XCTAssertNil(try settings.lastExportAt(), "lastExportAt 默认未打标")
        XCTAssertEqual(try settings.inboxQueueOrder(), .lifo, "inboxQueueOrder 默认 LIFO")
    }

    func test_roundTripPersistsContractKeysAndRawValues() throws {
        let db = try TestHelpers.makeDatabase()
        let settings = SettingsStore(database: db)

        try settings.setThemeMode(.dark)
        try settings.setContinuousCapture(true)
        try settings.setReliefExit(true)
        try settings.setTrashCycleDays(7)
        try settings.setArchiveMode(.manual)
        try settings.setReviewCycle(.threeDays)
        try settings.setReviewNotify(true)
        try settings.setAutoExport(false)
        try settings.setExportDir("/tmp/monotask-export")
        try settings.setLastExportDay("2026-11-14")
        try settings.setLastExportAt(1_769_904_000_000)
        try settings.setInboxQueueOrder(.fifo)

        XCTAssertEqual(try settings.themeMode(), .dark)
        XCTAssertTrue(try settings.continuousCapture())
        XCTAssertTrue(try settings.reliefExit())
        XCTAssertEqual(try settings.trashCycleDays(), 7)
        XCTAssertEqual(try settings.archiveMode(), .manual)
        XCTAssertEqual(try settings.reviewCycle(), .threeDays)
        XCTAssertTrue(try settings.reviewNotify())
        XCTAssertFalse(try settings.autoExport())
        XCTAssertEqual(try settings.exportDir(), "/tmp/monotask-export")
        XCTAssertEqual(try settings.lastExportDay(), "2026-11-14")
        XCTAssertEqual(try settings.lastExportAt(), 1_769_904_000_000)
        XCTAssertEqual(try settings.inboxQueueOrder(), .fifo)

        // 落库键名与存储形态逐字对齐 Flutter local_meta
        XCTAssertEqual(try db.metaGet("themeMode"), "dark")
        XCTAssertEqual(try db.metaGet("continuousCapture"), "1")
        XCTAssertEqual(try db.metaGet("reliefExit"), "1")
        XCTAssertEqual(try db.metaGet("trashCycleDays"), "7")
        XCTAssertEqual(try db.metaGet("archiveMode"), "manual")
        XCTAssertEqual(try db.metaGet("reviewCycle"), "3days")
        XCTAssertEqual(try db.metaGet("reviewNotify"), "1")
        XCTAssertEqual(try db.metaGet("autoExport"), "0")
        XCTAssertEqual(try db.metaGet("exportDir"), "/tmp/monotask-export")
        XCTAssertEqual(try db.metaGet("lastExportDay"), "2026-11-14")
        XCTAssertEqual(try db.metaGet("lastExportAt"), "1769904000000")
        XCTAssertEqual(try db.metaGet("inboxQueueOrder"), "fifo")
    }

    func test_falseBooleansPersistAsZero() throws {
        let db = try TestHelpers.makeDatabase()
        let settings = SettingsStore(database: db)

        try settings.setContinuousCapture(true)
        try settings.setContinuousCapture(false)
        try settings.setReviewNotify(false)

        XCTAssertFalse(try settings.continuousCapture(), "写 false 后读回 false")
        XCTAssertEqual(try db.metaGet("continuousCapture"), "0", "false 落 '0'")
        XCTAssertEqual(try db.metaGet("reviewNotify"), "0", "未开过直接写 false 也落 '0'")
    }

    func test_settingsPersistAcrossDatabaseReopen() throws {
        let path = TestHelpers.tempDatabasePath()
        defer { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }

        let db = try AppDatabase(path: path)
        try SettingsStore(database: db).setThemeMode(.light)
        try SettingsStore(database: db).setTrashCycleDays(90)
        try SettingsStore(database: db).setInboxQueueOrder(.fifo)

        let reopened = SettingsStore(database: try AppDatabase(path: path))
        XCTAssertEqual(try reopened.themeMode(), .light, "重开库后主题保持")
        XCTAssertEqual(try reopened.trashCycleDays(), 90, "重开库后清理周期保持")
        XCTAssertEqual(try reopened.inboxQueueOrder(), .fifo, "重开库后卡片池顺序保持")
    }

    func test_autoExportInvertedLogicOnlyExplicitZeroMeansOff() throws {
        let db = try TestHelpers.makeDatabase()
        let settings = SettingsStore(database: db)

        XCTAssertTrue(try settings.autoExport(), "未设置时默认开")
        try db.metaSet("autoExport", "0")
        XCTAssertFalse(try settings.autoExport(), "仅显式 '0' 为关")
        try db.metaSet("autoExport", "yes")
        XCTAssertTrue(try settings.autoExport(), "非 '0' 杂值仍视为开（对齐 Flutter != '0'）")
        try settings.setAutoExport(true)
        XCTAssertEqual(try db.metaGet("autoExport"), "1", "写回 true 落 '1'")
        XCTAssertTrue(try settings.autoExport())
        try settings.setAutoExport(false)
        XCTAssertEqual(try db.metaGet("autoExport"), "0")
        XCTAssertFalse(try settings.autoExport())
    }

    func test_purgeDueTrashZeroMeansNever() throws {
        let db = try TestHelpers.makeDatabase()
        let settings = SettingsStore(database: db)
        _ = try TestHelpers.seedItem(db, id: "t-old", kind: .action, status: .trashed,
                                     trashedAt: AppDatabase.wallClockMillis() - 40 * 86_400_000)

        try settings.setTrashCycleDays(0)
        XCTAssertEqual(try settings.purgeDueTrash(), 0, "0 = 永不清理")
        XCTAssertNotNil(try db.item("t-old"), "永不清理时到期条目仍在")

        try settings.setTrashCycleDays(30)
        XCTAssertEqual(try settings.purgeDueTrash(), 1, "改周期即触发清理（settings.md）")
        XCTAssertNil(try db.item("t-old"))
    }

    func test_purgeDueTrashUsesConfiguredCycle() throws {
        let db = try TestHelpers.makeDatabase()
        let settings = SettingsStore(database: db)
        _ = try TestHelpers.seedItem(db, id: "t-31", kind: .action, status: .trashed,
                                     trashedAt: AppDatabase.wallClockMillis() - 31 * 86_400_000)
        _ = try TestHelpers.seedItem(db, id: "t-10", kind: .action, status: .trashed,
                                     trashedAt: AppDatabase.wallClockMillis() - 10 * 86_400_000)

        XCTAssertEqual(try settings.purgeDueTrash(), 1, "默认 30 天：仅到期条目被清")
        XCTAssertNil(try db.item("t-31"))
        XCTAssertNotNil(try db.item("t-10"), "未到期条目保留")
    }
}
