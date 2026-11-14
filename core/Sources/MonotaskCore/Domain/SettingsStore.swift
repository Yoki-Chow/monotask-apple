import Foundation

/// 设置读写层（settings.md 全表 + collect.md / judge.md 持久化键）：
/// 全部经 local_meta KV 原语（metaGet/metaSet）落库，键名与默认值逐字对齐 Flutter
/// （settings_page.dart / collect_page.dart / actions_page.dart / markdown_exporter.dart）。
/// Swift 无 throws 计算属性（SE-0310 已回退），读写均为 throws 方法。
public final class SettingsStore {
    private let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    /// 外观主题：跟随系统 / 浅色 / 深色（settings.md appearance）。
    public enum ThemeMode: String {
        case system, light, dark
    }

    /// 归档方式：完成即自动归档 / 手动归档（actions_page.dart：mode != 'manual' 即自动）。
    public enum ArchiveMode: String {
        case auto, manual
    }

    /// 回顾周期（settings.md review-cycle）。
    public enum ReviewCycle: String {
        case daily
        case threeDays = "3days"
        case weekly
        case monthly
    }

    /// 卡片池顺序（judge.md queue-order）：最新收集优先 / 最早收集优先。
    public enum InboxQueueOrder: String {
        case lifo, fifo
    }

    private func raw(_ key: String) throws -> String? {
        try database.metaGet(key)
    }

    private func enumValue<T: RawRepresentable>(_ key: String, _ fallback: T) throws -> T
        where T.RawValue == String {
        guard let stored = try raw(key), let value = T(rawValue: stored) else { return fallback }
        return value
    }

    private func bool(_ key: String) throws -> Bool {
        try raw(key) == "1"
    }

    private func setBool(_ key: String, _ value: Bool) throws {
        try database.metaSet(key, value ? "1" : "0")
    }

    // —— 外观 ——

    public func themeMode() throws -> ThemeMode {
        try enumValue("themeMode", .system)
    }

    public func setThemeMode(_ value: ThemeMode) throws {
        try database.metaSet("themeMode", value.rawValue)
    }

    // —— 收集偏好 ——

    /// 连续收集（collect.md continuous-capture，默认关；键名见 collect_page.dart）。
    public func continuousCapture() throws -> Bool {
        try bool("continuousCapture")
    }

    public func setContinuousCapture(_ value: Bool) throws {
        try setBool("continuousCapture", value)
    }

    /// 收件箱减压出口（judge.md relief-exit，默认关）。
    public func reliefExit() throws -> Bool {
        try bool("reliefExit")
    }

    public func setReliefExit(_ value: Bool) throws {
        try setBool("reliefExit", value)
    }

    /// 卡片池顺序 LIFO / FIFO（judge.md queue-order），默认 LIFO。
    public func inboxQueueOrder() throws -> InboxQueueOrder {
        try enumValue("inboxQueueOrder", .lifo)
    }

    public func setInboxQueueOrder(_ value: InboxQueueOrder) throws {
        try database.metaSet("inboxQueueOrder", value.rawValue)
    }

    // —— 回收站 ——

    /// 垃圾箱清理周期天数，0 = 永不（settings.md trash-cleanup-cycle，默认 30）。
    public func trashCycleDays() throws -> Int {
        guard let stored = try raw("trashCycleDays"), let days = Int(stored) else { return 30 }
        return days
    }

    public func setTrashCycleDays(_ days: Int) throws {
        try database.metaSet("trashCycleDays", String(days))
    }

    /// settings.md：改周期即触发清理（对齐 Flutter settings_page 改 trashCycleDays 后立即 purgeExpiredTrash）。
    @discardableResult
    public func purgeDueTrash() throws -> Int {
        try database.purgeExpiredTrash(cycleDays: try trashCycleDays())
    }

    // —— 归档方式 ——

    public func archiveMode() throws -> ArchiveMode {
        try enumValue("archiveMode", .auto)
    }

    public func setArchiveMode(_ value: ArchiveMode) throws {
        try database.metaSet("archiveMode", value.rawValue)
    }

    // —— 回顾 ——

    public func reviewCycle() throws -> ReviewCycle {
        try enumValue("reviewCycle", .weekly)
    }

    public func setReviewCycle(_ value: ReviewCycle) throws {
        try database.metaSet("reviewCycle", value.rawValue)
    }

    public func reviewNotify() throws -> Bool {
        try bool("reviewNotify")
    }

    public func setReviewNotify(_ value: Bool) throws {
        try setBool("reviewNotify", value)
    }

    // —— 导出（settings.md export；打标由 MarkdownExporter 写、此处提供 typed 读回）——

    /// 每日自动导出（默认开，反逻辑：仅显式 '0' 为关，对齐 settings_page _invertedMetaSwitch）。
    public func autoExport() throws -> Bool {
        try raw("autoExport") != "0"
    }

    public func setAutoExport(_ value: Bool) throws {
        try setBool("autoExport", value)
    }

    /// 导出目录路径（iOS 的安全作用域书签由壳层负责，core 只存路径串）。
    public func exportDir() throws -> String? {
        try raw("exportDir")
    }

    public func setExportDir(_ path: String) throws {
        try database.metaSet("exportDir", path)
    }

    /// 上次导出日（yyyy-MM-dd 本地时区）。
    public func lastExportDay() throws -> String? {
        try raw("lastExportDay")
    }

    public func setLastExportDay(_ day: String) throws {
        try database.metaSet("lastExportDay", day)
    }

    /// 上次导出时间（epoch 毫秒）。
    public func lastExportAt() throws -> Int? {
        guard let stored = try raw("lastExportAt") else { return nil }
        return Int(stored)
    }

    public func setLastExportAt(_ millis: Int) throws {
        try database.metaSet("lastExportAt", String(millis))
    }
}
