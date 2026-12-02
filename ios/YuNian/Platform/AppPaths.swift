import Foundation

/// 路径解析 —— 替代 Android 侧的 `Context.getDatabasePath()` / `filesDir` / `cacheDir`。
///
/// ## 为什么数据库要放 Application Support 而不是 Documents
/// Rust 侧（`agent-native/src/native_gateway.rs`）按宿传入的 `db_path` 打开数据库，
/// 并在**同目录**写 `rust_agent_log.txt` 与 `rust_panic_last.txt`。Android 侧传的是
/// `context.getDatabasePath("yunian_database")`（无 `.db` 后缀，勿改）。
///
/// iOS 侧选择 Application Support：
///   - Documents 会被 iCloud 备份并可能对用户可见，日志与数据库都不该放那里；
///   - Caches 会被系统在存储紧张时回收，数据库放这里会丢数据。
/// Application Support 默认参与备份，但日志文件可用 `isExcludedFromBackup` 排除。
enum AppPaths {

    /// 与 Android 侧 `AppDatabase.DB_NAME` 保持一致（**无 `.db` 后缀**）。
    /// Rust 侧不关心文件名，但保持一致便于跨端排查与「导入 Android 库」。
    static let databaseName = "yunian_database"

    static let rustLogName = "rust_agent_log.txt"
    static let rustPanicName = "rust_panic_last.txt"

    enum PathError: Error {
        case unavailable(String)
    }

    /// Application Support 根目录（首次访问时创建）。
    static func applicationSupport() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("YuNian", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 数据库文件完整路径 —— 传给 Rust 的 `AgentGlobalConfig.db_path`。
    static func databaseURL() throws -> URL {
        try applicationSupport().appendingPathComponent(databaseName, isDirectory: false)
    }

    /// 把 `message_bodies.linkString` 解析成附件文件 URL。
    ///
    /// 支持两种历史形态（与旧 `ChatSession.attachmentURL` 一致）：
    /// - 文件名（iOS 发送路径写的是 `saveAttachment` 的文件名）→ attachments 目录下
    /// - 绝对路径（早期生图路径回填的是完整路径）→ 原样使用
    ///
    /// 删除消息时也用它来定位要清理的文件。
    static func attachmentURL(forLink link: String) -> URL? {
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.contains("/") { return URL(fileURLWithPath: value) }
        guard let dir = try? attachmentsDirectory() else { return nil }
        return dir.appendingPathComponent(value)
    }

    /// Rust 侧日志落点（与 db 同目录，跟随 Rust 的约定）。
    /// 聊天附件的落盘目录（第 244 轮）。
    ///
    /// 与 `stickersDirectory` 分开：表情是**资源库**（用户导入后长期复用），
    /// 附件是**消息内容**（跟着消息走，删消息该能连带删）。
    /// 混在一个目录里，将来做"清理表情库"会误删聊天图片。
    static func attachmentsDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func rustLogURL() throws -> URL {
        try applicationSupport().appendingPathComponent(rustLogName, isDirectory: false)
    }

    /// Agent 技能正文目录，对应 Android 的 `filesDir/agent_skills/<skillId>/content.md`。
    static func agentSkillsDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("agent_skills", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 表情包目录，对应 Android 的 `filesDir/stickers/`。
    static func stickersDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("stickers", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 本机自动备份目录（BACKLOG B9）。
    ///
    /// 与用户手动导出的文件分开：这些是**设备本地**的滚动备份
    /// （用钥匙串里的随机口令加密，重装后不可解密），
    /// 不参与「导出到文件」的流程，也不该被用户误当成可带走的备份。
    static func autoBackupDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("auto_backup", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 音色复刻（MiMo voiceclone）的参考音频样本目录。
    ///
    /// ## 为什么放磁盘而不是 app_meta
    /// `app_meta` 是 KV 字符串表，且与 Android 的备份导出共用。
    /// 一段 10MB 上限的音频转成 base64 再塞进 KV，会让每份备份都膨胀、
    /// 也会让 `metaValue` 的读取变慢。样本是**大二进制**，放文件系统更合适；
    /// `app_meta` 里只存文件名。
    ///
    /// 与 attachments / stickers 分开：它既不是消息内容，也不是表情资源，
    /// 清缓存或清理表情库时都不该被连带删除。
    static func ttsSamplesDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("tts_samples", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 生图产物目录（第 167 轮）。
    ///
    /// 对应 Kotlin `ImageGenerationService.kt:475` 的
    /// `GENERATED_IMAGE_DIR = "generated_images"`，落在
    /// `getExternalFilesDir`（ImageGenerationProvider.kt:51-55 要求持久目录，
    /// **不可用 cache** —— 否则重启丢图）。
    ///
    /// iOS 侧对应物是 Application Support（与数据库/表情同根），
    /// 已由 `applicationSupport()` 保证创建。
    static func generatedImagesDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("generated_images", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 生图文件的完整路径。
    ///
    /// 命名与 Kotlin 侧对齐：「时间戳_序号.png」，
    /// 便于跨端排查时不至于把两端的产物搞混。
    static func generatedImageURL(messageId: Int64) throws -> URL {
        try generatedImagesDirectory()
            .appendingPathComponent("gen_\(messageId).png", isDirectory: false)
    }

    /// 审计日志目录，对应 Android 的 `filesDir/lianyu_audit`。
    static func auditDirectory() throws -> URL {
        let dir = try applicationSupport().appendingPathComponent("audit", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 临时音频等缓存，对应 Android 的 `context.cacheDir/tts_audio`。
    static func ttsCacheDirectory() throws -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tts_audio", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 首次启动时把日志与 panic 文件排除出 iCloud 备份（诊断产物无需备份）。
    static func excludeDiagnosticsFromBackup() {
        for url in [try? rustLogURL(), try? rustPanicURL()].compactMap({ $0 }) {
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            var mutable = url
            try? mutable.setResourceValues(resourceValues)
        }
    }

    static func rustPanicURL() throws -> URL {
        try applicationSupport().appendingPathComponent(rustPanicName, isDirectory: false)
    }
}
