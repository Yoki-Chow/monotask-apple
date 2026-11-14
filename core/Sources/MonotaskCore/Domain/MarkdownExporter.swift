import Foundation
import GRDB

/// Markdown 导出（settings.md export / tags.md export-tags），逐行对齐 Flutter markdown_exporter.dart：
/// 一条目一文件，frontmatter 含 title/kind/status/tags（全路径记法）/时间戳，正文 = note。
/// 范围 = 全部非垃圾箱条目（searchItems("")，含归档）；已删标签（tombstone）不导出。
public final class MarkdownExporter {
    private let database: AppDatabase
    private let now: () -> Date

    /// 本地时区；毫秒三位、无时区后缀（对齐 Dart DateTime.toIso8601String 本地形态）。
    private let isoFormatter: DateFormatter
    private let dayFormatter: DateFormatter

    public init(database: AppDatabase, now: @escaping () -> Date = { Date() }) {
        self.database = database
        self.now = now
        isoFormatter = DateFormatter()
        isoFormatter.locale = Locale(identifier: "en_US_POSIX")
        isoFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
    }

    /// YAML 双引号标量：反斜杠先加倍、双引号再转义（对齐 Flutter _yaml）。
    private static func yaml(_ s: String) -> String {
        "\"" + s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func iso(_ millis: Int) -> String {
        isoFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    private func dayKey(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// 文件名：非法字符连串折叠为 '-'，去首尾 '-'，空则 untitled，拼 id 前 8 位（对齐 Flutter _fileName）。
    private static func fileName(for item: TaskItem) -> String {
        let cleaned = item.title
            .replacingOccurrences(of: "[\\\\/:*?\"<>|\\s]+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "^-+|-+$", with: "", options: .regularExpression)
        return "\(cleaned.isEmpty ? "untitled" : cleaned)-\(item.id.prefix(8)).md"
    }

    /// 存活标签全量（含组），全路径记法的父组解析依据。
    private func aliveTags() throws -> [String: Tag] {
        try database.dbQueue.read { db in
            let tags = try Tag.fetchAll(db, sql: "SELECT * FROM \"tags\" WHERE \"deleted\" = 0")
            return Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        }
    }

    /// 条目当前挂载的存活标签 id（对齐 Flutter tagsForItem：join 后滤 deleted = 0）。
    private func aliveTagIDs(itemID: String) throws -> [String] {
        try database.dbQueue.read { db in
            try String.fetchAll(db, sql: """
                SELECT it."tagID" FROM "item_tags" AS it
                JOIN "tags" AS t ON t."id" = it."tagID"
                WHERE it."itemID" = ? AND t."deleted" = 0
                """, arguments: [itemID])
        }
    }

    /// 全路径记法：父组存活且存在则 `组/子标签`，否则只写名（tags.md export-tags）。
    private func tagPaths(itemID: String, tagsById: [String: Tag]) throws -> [String] {
        try aliveTagIDs(itemID: itemID).compactMap { tagsById[$0] }.map { tag -> String in
            if let parentID = tag.parentID, let parent = tagsById[parentID] {
                return "\(parent.name)/\(tag.name)"
            }
            return tag.name
        }.sorted()
    }

    @discardableResult
    public func exportTo(directoryPath: String) throws -> Int {
        let items = try database.searchItems("")
        let tagsById = try aliveTags()
        var count = 0
        for item in items {
            var lines = [
                "---",
                "title: \(Self.yaml(item.title))",
                "kind: \(item.kind.rawValue)",
                "status: \(item.status.rawValue)",
            ]
            let paths = try tagPaths(itemID: item.id, tagsById: tagsById)
            if !paths.isEmpty {
                lines.append("tags: [\(paths.map(Self.yaml).joined(separator: ", "))]")
            }
            if let scheduledAt = item.scheduledAt {
                lines.append("scheduledAt: \(iso(scheduledAt))")
            }
            lines.append("updatedAt: \(iso(item.updatedAt))")
            lines.append("---")
            var content = lines.joined(separator: "\n") + "\n"
            if let note = item.note, !note.isEmpty {
                content += "\n" + note + "\n"
            }
            let path = (directoryPath as NSString).appendingPathComponent(Self.fileName(for: item))
            try content.write(toFile: path, atomically: true, encoding: .utf8)
            count += 1
        }
        return count
    }

    /// 手动立即导出：同样更新 lastExportDay / lastExportAt（settings.md export）。
    @discardableResult
    public func exportNow(directoryPath: String) throws -> Int {
        let count = try exportTo(directoryPath: directoryPath)
        let now = self.now()
        try database.metaSet("lastExportDay", dayKey(now))
        try database.metaSet("lastExportAt", String(Int(now.timeIntervalSince1970 * 1000)))
        return count
    }

    /// 每日首次启动自动导出（settings.md：默认开、当日只跑一次）。
    /// 返回本次导出条目数；开关关 / 未配置目录 / 目录不存在 / 今日已导出 → 0。
    /// 目录不存在不创建（对齐 Flutter）。
    @discardableResult
    public func autoExportIfDue() throws -> Int {
        if try database.metaGet("autoExport") == "0" { return 0 }
        guard let dirPath = try database.metaGet("exportDir"), !dirPath.isEmpty else { return 0 }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dirPath, isDirectory: &isDirectory),
              isDirectory.boolValue else { return 0 }
        if try database.metaGet("lastExportDay") == dayKey(now()) { return 0 }
        return try exportNow(directoryPath: dirPath)
    }
}
