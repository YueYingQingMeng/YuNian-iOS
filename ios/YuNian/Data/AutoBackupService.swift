import Foundation
import Security
import os

/// 本机自动备份（BACKLOG B9）。
///
/// ## 语义先说清楚（界面上的说明与本文件同一口径）
/// iOS 上 App 不能后台常驻、也没有可靠的定时唤醒。所以「自动备份」
/// **不是后台任务**，而是「打开 App 时补做」：距上次成功超过设定间隔
/// （默认 24 小时）就在启动时跑一次。这对"每天都会开一两次"的聊天 App
/// 够用，但不能承诺"哪怕一个月不开机、每天也有一份"。
///
/// ## 为什么用钥匙串里的随机口令
/// 自动备份不能每次弹口令输入。首次生成 32 字节随机数存进 Keychain，
/// 之后都用它加密。代价是**这些文件只在本机可恢复**：重装 / 换机后
/// 口令丢失，文件解不开。要带走的备份仍走用户自设口令的手动导出 ——
/// 两条路的分工在界面脚注里写明，不让用户误解。
///
/// ## 保留策略
/// 只保留最近 `keep` 份（默认 3）。滚动删除最旧的，避免悄悄吃满存储。
enum AutoBackupService {

    private static let log = Logger(subsystem: "com.yunian.ai", category: "auto.backup")

    static let lastAtKey = "auto_backup.last_at"
    static let intervalHoursKey = "auto_backup.interval_hours"
    static let keepKey = "auto_backup.keep"
    static let lastErrorKey = "auto_backup.last_error"

    static let defaultIntervalHours = 24
    static let defaultKeep = 3

    /// 一份自动备份。
    struct Entry: Identifiable, Equatable {
        var url: URL
        var date: Date
        var bytes: Int

        var id: String { url.lastPathComponent }
        var fileName: String { url.lastPathComponent }
    }

    enum AutoBackupError: Error, CustomStringConvertible {
        case keychainUnavailable(String)
        case writeFailed(String)

        var description: String {
            switch self {
            case .keychainUnavailable(let detail): return "钥匙串不可用：\(detail)"
            case .writeFailed(let detail): return "写入失败：\(detail)"
            }
        }
    }

    // MARK: - 目录与列表

    /// **仅测试用**：把备份目录指向临时目录，避免污染真实 App 容器。
    static var directoryOverride: URL?

    private static func backupDirectory() throws -> URL {
        if let directoryOverride {
            try FileManager.default.createDirectory(
                at: directoryOverride, withIntermediateDirectories: true
            )
            return directoryOverride
        }
        return try AppPaths.autoBackupDirectory()
    }

    static func list() -> [Entry] {
        guard let dir = try? backupDirectory(),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
              )
        else { return [] }
        return urls
            .filter { $0.pathExtension == "lybk" }
            .compactMap { url in
                let values = try? url.resourceValues(
                    forKeys: [.contentModificationDateKey, .fileSizeKey]
                )
                return Entry(
                    url: url,
                    date: values?.contentModificationDate ?? .distantPast,
                    bytes: values?.fileSize ?? 0
                )
            }
            .sorted { $0.date > $1.date }
    }

    // MARK: - 配置

    static func intervalHours(repo: ApiConfigRepository) -> Int {
        if let raw = try? repo.metaValue(forKey: intervalHoursKey),
           let value = Int(raw), value > 0 {
            return value
        }
        return defaultIntervalHours
    }

    static func keepCount(repo: ApiConfigRepository) -> Int {
        if let raw = try? repo.metaValue(forKey: keepKey),
           let value = Int(raw), value > 0 {
            return value
        }
        return defaultKeep
    }

    static func lastBackupDate(repo: ApiConfigRepository) -> Date? {
        guard let raw = try? repo.metaValue(forKey: lastAtKey),
              let ms = Int64(raw), ms > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    static func lastError(repo: ApiConfigRepository) -> String? {
        guard let raw = try? repo.metaValue(forKey: lastErrorKey), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    // MARK: - 执行

    /// 是否到了该备份的时间（纯逻辑，可单测）。
    static func isDue(repo: ApiConfigRepository, now: Date = Date()) -> Bool {
        guard let last = lastBackupDate(repo: repo) else { return true }
        return now.timeIntervalSince(last) >= Double(intervalHours(repo: repo)) * 3600
    }

    /// 启动时调用：到期才备份；任何错误都只落 `last_error`，不向上抛。
    static func runIfDue(database: YuNianDatabase, repo: ApiConfigRepository) {
        guard isDue(repo: repo) else { return }
        do {
            let entry = try backupNow(database: database, repo: repo)
            log.info("自动备份完成：\(entry.fileName, privacy: .public)（\(entry.bytes) 字节）")
        } catch {
            let message = (error as? AutoBackupError)?.description
                ?? error.localizedDescription
            try? repo.setMetaValue(message, forKey: lastErrorKey)
            log.error("自动备份失败：\(message, privacy: .public)")
        }
    }

    /// 立即备份一次（界面按钮与启动补做共用）。
    ///
    /// - Parameter passwordOverride: **仅测试用**。未签名的测试宿主没有钥匙串，
    ///   传一个固定口令即可验证备份/恢复逻辑本身。
    @discardableResult
    static func backupNow(database: YuNianDatabase,
                          repo: ApiConfigRepository,
                          passwordOverride: String? = nil) throws -> Entry {
        let password = try passwordOverride ?? passphrase()
        let result = try BackupExporter.exportFile(database: database, password: password)
        let dir = try backupDirectory()
        let name = "auto-\(fileNameTimestamp(Date())).lybk"
        let url = dir.appendingPathComponent(name)
        do {
            try result.data.write(to: url, options: .atomic)
        } catch {
            throw AutoBackupError.writeFailed(error.localizedDescription)
        }
        prune(repo: repo)
        try? repo.setMetaValue(String(Int64(Date().timeIntervalSince1970 * 1000)),
                               forKey: lastAtKey)
        try? repo.setMetaValue("", forKey: lastErrorKey)
        return Entry(url: url,
                     date: Date(),
                     bytes: result.data.count)
    }

    /// 从一份自动备份恢复（口令来自钥匙串）。
    ///
    /// - Parameter passwordOverride: 仅测试用，理由同 `backupNow`。
    static func restore(entry: Entry,
                        database: YuNianDatabase,
                        passwordOverride: String? = nil) throws -> BackupRestorer.Outcome {
        let password = try passwordOverride ?? passphrase()
        let data = try Data(contentsOf: entry.url)
        let plaintext = try BackupCrypto.decrypt(data, password: password)
        return try BackupRestorer.restore(plaintext: plaintext, database: database)
    }

    static func delete(_ entry: Entry) {
        try? FileManager.default.removeItem(at: entry.url)
    }

    // MARK: - 内部

    /// 口令：首次生成 32 字节随机数，之后复用。
    ///
    /// 故意**不吞掉钥匙串错误**：没有钥匙串就做不了自动备份，
    /// 界面应看到真实原因（例如未签名的模拟器构建）。
    static func passphrase() throws -> String {
        if let existing = KeychainStore.string(for: KeychainStore.Key.autoBackupPassphrase),
           !existing.isEmpty {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw AutoBackupError.keychainUnavailable("随机数生成失败（\(status)）")
        }
        let value = Data(bytes).base64EncodedString()
        do {
            try KeychainStore.set(value, for: KeychainStore.Key.autoBackupPassphrase)
        } catch {
            throw AutoBackupError.keychainUnavailable(
                String(describing: error)
            )
        }
        return value
    }

    private static func prune(repo: ApiConfigRepository) {
        let keep = keepCount(repo: repo)
        let entries = list()
        guard entries.count > keep else { return }
        for entry in entries.dropFirst(keep) {
            try? FileManager.default.removeItem(at: entry.url)
        }
    }

    private static func fileNameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // 带毫秒：同一秒内连续点「立即备份」不应互相覆盖
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: date)
    }
}
