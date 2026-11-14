import XCTest
@testable import MonotaskCore

/// MarkdownExporter：frontmatter 快照 / 文件名清洗 / 范围 / 打标 / 自动导出分支，
/// 逐行对齐 Flutter markdown_exporter.dart。
final class MarkdownExporterTests: XCTestCase {
    private var exportDirs: [String] = []

    override func tearDown() {
        for dir in exportDirs {
            try? FileManager.default.removeItem(atPath: dir)
        }
        exportDirs.removeAll()
        super.tearDown()
    }

    private func makeExportDir() -> String {
        let dir = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("monotask-export-" + UUID().uuidString)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        exportDirs.append(dir)
        return dir
    }

    private func isoFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return formatter
    }

    private func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private func readFile(_ dir: String, _ name: String) throws -> String {
        try String(contentsOfFile: (dir as NSString).appendingPathComponent(name), encoding: .utf8)
    }

    private func fileCount(_ dir: String) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: dir).count
    }

    func test_frontmatterSnapshotWithFullPathTagsEscapingAndNote() throws {
        let db = try TestHelpers.makeDatabase()
        try TestHelpers.seedTag(db, id: "g1", name: "工作", isGroup: true)
        try TestHelpers.seedTag(db, id: "c1", name: "深排", parentID: "g1")
        try TestHelpers.seedTag(db, id: "t1", name: "在家")
        try TestHelpers.seedTag(db, id: "dead", name: "已删", parentID: "g1")
        try db.dbQueue.write { d in
            try d.execute(sql: "UPDATE \"tags\" SET \"deleted\" = 1 WHERE \"id\" = ?", arguments: ["dead"])
        }

        let scheduled = 1_769_904_000_000
        let updated = 1_769_990_400_000
        _ = try TestHelpers.seedItem(db, id: "aaaaaaaa-1111-2222-3333-444444444444",
                                     kind: .action, status: .active,
                                     title: "含\"引号\"与\\反斜杠", note: "正文第一行",
                                     scheduledAt: scheduled, updatedAt: updated)
        try TestHelpers.seedItemTag(db, itemID: "aaaaaaaa-1111-2222-3333-444444444444", tagID: "c1")
        try TestHelpers.seedItemTag(db, itemID: "aaaaaaaa-1111-2222-3333-444444444444", tagID: "t1")
        try TestHelpers.seedItemTag(db, itemID: "aaaaaaaa-1111-2222-3333-444444444444", tagID: "dead")

        let dir = makeExportDir()
        let exporter = MarkdownExporter(database: db)
        XCTAssertEqual(try exporter.exportTo(directoryPath: dir), 1, "一条目一文件")

        let formatter = isoFormatter()
        let expectedScheduled = formatter.string(from: Date(timeIntervalSince1970: Double(scheduled) / 1000))
        let expectedUpdated = formatter.string(from: Date(timeIntervalSince1970: Double(updated) / 1000))
        let expected = #"""
        ---
        title: "含\"引号\"与\\反斜杠"
        kind: action
        status: active
        tags: ["在家", "工作/深排"]
        scheduledAt: \#(expectedScheduled)
        updatedAt: \#(expectedUpdated)
        ---

        正文第一行

        """#
        let content = try readFile(dir, "含-引号-与-反斜杠-aaaaaaaa.md")
        XCTAssertEqual(content, expected, "frontmatter 字段、顺序、转义与正文空行须逐字节一致")
    }

    func test_omitsTagsAndScheduledAtLinesWhenAbsent() throws {
        let db = try TestHelpers.makeDatabase()
        let updated = 1_769_904_000_000
        _ = try TestHelpers.seedItem(db, id: "bbbbbbbb-1111-2222-3333-444444444444",
                                     title: "裸条目", updatedAt: updated)
        _ = try TestHelpers.seedItem(db, id: "cccccccc-1111-2222-3333-444444444444",
                                     title: "空注解", note: "", updatedAt: updated)

        let dir = makeExportDir()
        XCTAssertEqual(try MarkdownExporter(database: db).exportTo(directoryPath: dir), 2)

        let formatter = isoFormatter()
        let expectedUpdated = formatter.string(from: Date(timeIntervalSince1970: Double(updated) / 1000))
        let expected = #"""
        ---
        title: "裸条目"
        kind: inbox
        status: inbox
        updatedAt: \#(expectedUpdated)
        ---

        """#
        XCTAssertEqual(try readFile(dir, "裸条目-bbbbbbbb.md"), expected, "无标签无日程无注解：省略 tags / scheduledAt 行且无正文")
        XCTAssertEqual(try readFile(dir, "空注解-cccccccc.md"),
                       expected.replacingOccurrences(of: "裸条目", with: "空注解").replacingOccurrences(of: "bbbbbbbb", with: "cccccccc"),
                       "空字符串注解等同无注解")
    }

    func test_exportRangeIncludesArchivedButExcludesTrashed() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "dddddddd-1111-2222-3333-444444444444",
                                     kind: .action, status: .active, title: "活跃")
        _ = try TestHelpers.seedItem(db, id: "eeeeeeee-1111-2222-3333-444444444444",
                                     kind: .action, status: .archived, title: "已归档")
        _ = try TestHelpers.seedItem(db, id: "ffffffff-1111-2222-3333-444444444444",
                                     kind: .action, status: .trashed, title: "已删除",
                                     trashedAt: AppDatabase.wallClockMillis())

        let dir = makeExportDir()
        XCTAssertEqual(try MarkdownExporter(database: db).exportTo(directoryPath: dir), 2,
                       "范围 = 全部非垃圾箱条目（含归档）")
        XCTAssertEqual(try fileCount(dir), 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("已归档-eeeeeeee.md")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("已删除-ffffffff.md")),
                       "垃圾箱条目不导出")
    }

    func test_fileNameCleaningFoldsIllegalRunsAndFallsBackToUntitled() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "11111111-1111-2222-3333-444444444444",
                                     title: "a/b\\c:d*e?f\"g<h>i|j k")
        _ = try TestHelpers.seedItem(db, id: "22222222-1111-2222-3333-444444444444",
                                     title: "///???")
        _ = try TestHelpers.seedItem(db, id: "33333333-1111-2222-3333-444444444444",
                                     title: "  边缘  ")

        let dir = makeExportDir()
        XCTAssertEqual(try MarkdownExporter(database: db).exportTo(directoryPath: dir), 3)
        XCTAssertEqual(try fileCount(dir), 3, "清洗后的文件名不冲突")
        XCTAssertTrue(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("a-b-c-d-e-f-g-h-i-j-k-11111111.md")),
                      "非法字符连串折叠为单个 -")
        XCTAssertTrue(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("untitled-22222222.md")),
                      "全非法回退 untitled，仍拼 id 前 8 位")
        XCTAssertTrue(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("边缘-33333333.md")),
                      "首尾 - 与空白剥离")
    }

    func test_exportNowStampsLastExportDayAndAt() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "12345678-1111-2222-3333-444444444444", title: "打标")
        let fixedMillis = 1_769_904_000_000
        let exporter = MarkdownExporter(database: db) {
            Date(timeIntervalSince1970: Double(fixedMillis) / 1000)
        }

        let dir = makeExportDir()
        XCTAssertEqual(try exporter.exportNow(directoryPath: dir), 1)
        let expectedDay = dayFormatter().string(from: Date(timeIntervalSince1970: Double(fixedMillis) / 1000))
        XCTAssertEqual(try db.metaGet("lastExportDay"), expectedDay, "lastExportDay = 本地 yyyy-MM-dd")
        XCTAssertEqual(try db.metaGet("lastExportAt"), "1769904000000", "lastExportAt = epoch 毫秒")
    }

    func test_autoExportIfDueReturnsZeroWhenSwitchOff() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "12345678-1111-2222-3333-444444444444", title: "不该导出")
        try db.metaSet("autoExport", "0")
        try db.metaSet("exportDir", makeExportDir())
        let exporter = MarkdownExporter(database: db, now: { Date(timeIntervalSince1970: 1_769_904_000) })

        XCTAssertEqual(try exporter.autoExportIfDue(), 0, "开关关 → 0")
        XCTAssertNil(try db.metaGet("lastExportDay"), "不导出不打标")
        let dir = try XCTUnwrap(try db.metaGet("exportDir"))
        XCTAssertEqual(try fileCount(dir), 0)
    }

    func test_autoExportIfDueReturnsZeroWhenDirUnsetOrEmpty() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "12345678-1111-2222-3333-444444444444", title: "不该导出")
        let exporter = MarkdownExporter(database: db, now: { Date(timeIntervalSince1970: 1_769_904_000) })

        XCTAssertEqual(try exporter.autoExportIfDue(), 0, "未配置目录 → 0")
        try db.metaSet("exportDir", "")
        XCTAssertEqual(try exporter.autoExportIfDue(), 0, "空串目录 → 0")
        XCTAssertNil(try db.metaGet("lastExportDay"))
    }

    func test_autoExportIfDueReturnsZeroWhenDirMissingAndNeverCreatesIt() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "12345678-1111-2222-3333-444444444444", title: "不该导出")
        let missing = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("monotask-missing-" + UUID().uuidString)
        try db.metaSet("exportDir", missing)
        let exporter = MarkdownExporter(database: db, now: { Date(timeIntervalSince1970: 1_769_904_000) })

        XCTAssertEqual(try exporter.autoExportIfDue(), 0, "目录不存在 → 0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing), "目录不存在不创建（对齐 Flutter）")
        XCTAssertNil(try db.metaGet("lastExportDay"))
    }

    func test_autoExportIfDueReturnsZeroWhenAlreadyExportedToday() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "12345678-1111-2222-3333-444444444444", title: "不该导出")
        let fixedNow = Date(timeIntervalSince1970: 1_769_904_000)
        try db.metaSet("exportDir", makeExportDir())
        try db.metaSet("lastExportDay", dayFormatter().string(from: fixedNow))
        let exporter = MarkdownExporter(database: db, now: { fixedNow })

        XCTAssertEqual(try exporter.autoExportIfDue(), 0, "当日已导出 → 0")
        let dir = try XCTUnwrap(try db.metaGet("exportDir"))
        XCTAssertEqual(try fileCount(dir), 0)
    }

    func test_autoExportIfDueExportsWhenDueAndOnlyOncePerDay() throws {
        let db = try TestHelpers.makeDatabase()
        _ = try TestHelpers.seedItem(db, id: "12345678-1111-2222-3333-444444444444", title: "到期甲")
        _ = try TestHelpers.seedItem(db, id: "87654321-1111-2222-3333-444444444444", title: "到期乙")
        let fixedMillis = 1_769_904_000_000
        let exporter = MarkdownExporter(database: db) {
            Date(timeIntervalSince1970: Double(fixedMillis) / 1000)
        }
        try db.metaSet("exportDir", makeExportDir())

        XCTAssertEqual(try exporter.autoExportIfDue(), 2, "到期：按 exportDir 导出全部条目")
        let dir = try XCTUnwrap(try db.metaGet("exportDir"))
        XCTAssertEqual(try fileCount(dir), 2)
        XCTAssertEqual(try db.metaGet("lastExportDay"),
                       dayFormatter().string(from: Date(timeIntervalSince1970: Double(fixedMillis) / 1000)))
        XCTAssertEqual(try db.metaGet("lastExportAt"), "1769904000000")
        XCTAssertEqual(try exporter.autoExportIfDue(), 0, "当日第二次 → 0")
    }
}
