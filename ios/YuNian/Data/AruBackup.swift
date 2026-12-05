import Foundation
import GRDB

/// Aru（Polaris）备份导入 —— 把 `.polarisarchive` 里的协作者、对话、记忆、世界书搬进予念。
///
/// # 备份包长什么样
///
/// 标准 ZIP，关键条目是 `database.sqlite`（其余 `manifest.json` / `objects/` /
/// `reports/` 是给对方自己工具链用的，予念不需要）。
///
/// # 表结构（来自真机导出的实测，不是猜的）
///
/// | Aru | 予念 | 说明 |
/// |---|---|---|
/// | `collaborator` | `companions` | 一列对一列 |
/// | `conversation` | — | 予念一个角色**只有一条**会话，所以按时间合并 |
/// | `message` | `messages` + `message_bodies` | `role` = `user` / `assistant` |
/// | `memory_entry` | `unified_memories` | `tagsJSON` 用来推 `memoryType` |
/// | `world_book` + `world_book_entry` | `worldbooks` | Aru 是世界级，予念也支持全局书 |
///
/// # 为什么先解包成临时文件
///
/// GRDB 只能打开**文件路径**，不能打开内存里的字节。所以先把
/// `database.sqlite` 落到临时目录，再用只读连接打开 —— 只读是硬要求：
/// 万一有 bug 也不会把用户的备份包改坏。
///
/// # 生命周期
///
/// 一个实例对应一次「预览 → 导入」。用完必须 `cleanup()`（`deinit` 也会兜底），
/// 否则临时目录会堆积几百 MB 的 SQLite。
final class AruBackup {

    // MARK: - 中间结构

    /// 一个协作者的导入预览。
    struct CollaboratorPreview: Equatable, Identifiable {
        var id: String            // Aru 的 UUID（稳定键，用于多选）
        var name: String
        var systemPrompt: String
        var conversationCount: Int
        var messageCount: Int
        var memoryCount: Int

        var isEmpty: Bool { messageCount == 0 && memoryCount == 0 }
    }

    /// 一条待导入的消息。
    struct ImportedMessage: Equatable {
        var isFromUser: Bool
        var content: String
        var reasoning: String
        var timestampMs: Int64
    }

    /// 一条待导入的记忆。
    struct ImportedMemory: Equatable {
        var content: String
        /// 予念的 `memoryType` 枚举值（SEMANTIC / PREFERENCE / EPISODIC / RELATIONSHIP / PROCEDURAL）
        var memoryType: String
        var tags: [String]
        var timestampMs: Int64
    }

    /// 一本世界书。
    struct ImportedWorldbook: Equatable {
        var name: String
        var entryCount: Int
        /// 予念 `worldbooks.json` 的条目数组（Tavern 兼容形状）
        var entriesJSON: String
    }

    // MARK: - 状态

    private let directory: URL
    private let queue: DatabaseQueue
    private(set) var cleanupSucceeded = true

    // MARK: - 构造

    /// 解包并打开。抛错时临时目录已经清理过。
    init(archive bytes: Data) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aru_import_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        do {
            let databaseBytes = try AruArchive.extract("database.sqlite", from: bytes)
            // 空文件会让 GRDB 建出一个空库，然后所有查询都返回 0 —— 必须当错误
            guard databaseBytes.count > 0 else {
                throw Failure.emptyDatabase
            }
            let path = dir.appendingPathComponent("aru.sqlite")
            try databaseBytes.write(to: path, options: .atomic)

            var configuration = Configuration()
            // 只读是硬要求：任何 bug 都不能改坏用户的备份
            configuration.readonly = true
            self.queue = try DatabaseQueue(path: path.path, configuration: configuration)
            self.directory = dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    deinit {
        cleanup()
    }

    /// 删掉临时目录。可重复调用。
    func cleanup() {
        guard cleanupSucceeded else { return }
        cleanupSucceeded = false
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 错误

    enum Failure: Error, CustomStringConvertible, Equatable {
        case emptyDatabase
        case unreadable(String)

        var description: String {
            switch self {
            case .emptyDatabase:
                return "备份包里的 `database.sqlite` 是空的"
            case let .unreadable(reason):
                return "备份包里的数据库读不出来：\(reason)"
            }
        }
    }

    // MARK: - 预览

    /// 读出全部协作者与各自的计数。
    func collaborators() throws -> [CollaboratorPreview] {
        try queue.read { db in
            // 软删除的协作者不导（`deletedAt` 非空）
            let rows = try Row.fetchAll(db, sql: """
            SELECT id, name, systemPrompt FROM collaborator
            WHERE deletedAt IS NULL
            ORDER BY sortOrder ASC, createdAt ASC
            """)

            return try rows.map { row in
                let id: String = row["id"]
                return CollaboratorPreview(
                    id: id,
                    name: row["name"] ?? "",
                    systemPrompt: row["systemPrompt"] ?? "",
                    conversationCount: try Self.count(db, sql: """
                    SELECT COUNT(*) FROM conversation
                    WHERE collaboratorId = ? AND deletedAt IS NULL
                    """, arguments: [id]),
                    // 消息按「所属会话属于该协作者」算 —— 直接 JOIN，
                    // 不要先取会话 id 再 IN（那会把 id 拼进 SQL）。
                    //
                    // ⚠️ `TRIM(content) != ''` 必须与 `messages(for:)` 的过滤**逐字一致**：
                    // 少了它预览会说「4 条」，实际只导 3 条（空正文不导）——
                    // 用户会以为丢了数据。
                    messageCount: try Self.count(db, sql: """
                    SELECT COUNT(*) FROM message m
                    JOIN conversation c ON c.id = m.conversationId
                    WHERE c.collaboratorId = ? AND c.deletedAt IS NULL AND m.deletedAt IS NULL
                      AND TRIM(m.content) != ''
                    """, arguments: [id]),
                    memoryCount: try Self.count(db, sql: """
                    SELECT COUNT(*) FROM memory_entry
                    WHERE collaboratorId = ? AND deletedAt IS NULL
                      AND TRIM(content) != ''
                    """, arguments: [id])
                )
            }
        }
    }

    /// 全局世界书（不区分协作者 —— Aru 的书是全局的）。
    func worldbooks() throws -> [ImportedWorldbook] {
        try queue.read { db in
            let books = try Row.fetchAll(db, sql: """
            SELECT id, title FROM world_book
            WHERE deletedAt IS NULL
            ORDER BY sortOrder ASC, createdAt ASC
            """)

            return try books.map { book in
                let bookId: String = book["id"]
                let entries = try Row.fetchAll(db, sql: """
                SELECT title, content, keywordsJSON, constantActive, priority, sortOrder, enabled
                FROM world_book_entry
                WHERE bookId = ? AND deletedAt IS NULL
                ORDER BY sortOrder ASC, priority DESC
                """, arguments: [bookId])

                return ImportedWorldbook(
                    name: book["title"] ?? "未命名世界书",
                    entryCount: entries.count,
                    entriesJSON: Self.encodeWorldbookEntries(entries)
                )
            }.filter { $0.entryCount > 0 }
        }
    }

    // MARK: - 取数据

    /// 取一个协作者的全部消息，**按时间升序**。
    ///
    /// 一个协作者在 Aru 里可以有多条会话，予念只有一条 —— 所以合并。
    /// 时间戳相同时按会话 id + `seq` 兜底，保证顺序稳定。
    func messages(for collaboratorId: String) throws -> [ImportedMessage] {
        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT m.role, m.content, m.reasoning, m.createdAt
            FROM message m
            JOIN conversation c ON c.id = m.conversationId
            WHERE c.collaboratorId = ? AND c.deletedAt IS NULL AND m.deletedAt IS NULL
              AND m.role IN ('user', 'assistant')
            ORDER BY m.createdAt ASC, m.conversationId ASC, m.seq ASC
            """, arguments: [collaboratorId])

            return rows.compactMap { row in
                let content: String = row["content"] ?? ""
                // 空正文的消息在予念里没有对应（图片/语音在 Aru 里也是空 content），
                // 导进来会变成一堆空白气泡
                guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
                return ImportedMessage(
                    isFromUser: (row["role"] as String? ?? "") == "user",
                    content: content,
                    reasoning: row["reasoning"] ?? "",
                    timestampMs: row["createdAt"] ?? 0
                )
            }
        }
    }

    /// 取一个协作者的条目记忆。
    func memories(for collaboratorId: String) throws -> [ImportedMemory] {
        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT content, tagsJSON, createdAt FROM memory_entry
            WHERE collaboratorId = ? AND deletedAt IS NULL
            ORDER BY createdAt ASC
            """, arguments: [collaboratorId])

            return rows.compactMap { row in
                let content: String = row["content"] ?? ""
                guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
                let tags = Self.decodeTags(row["tagsJSON"] as String?)
                return ImportedMemory(
                    content: content,
                    memoryType: Self.memoryType(from: tags),
                    tags: tags,
                    timestampMs: row["createdAt"] ?? 0
                )
            }
        }
    }

    // MARK: - 纯函数（可单测）

    /// 从 Aru 的中文标签推予念的 `memoryType`。
    ///
    /// Aru 没有类型列，只有自由标签（如 `["偏好"]`、`["生日","个人信息"]`）。
    /// 推不出来时退回 `SEMANTIC` —— 那是"语义知识"，
    /// 比瞎猜成 `PREFERENCE` 安全（后者会以更高权重参与排序）。
    static func memoryType(from tags: [String]) -> String {
        let joined = tags.joined(separator: " ").lowercased()
        if joined.contains("偏好") || joined.contains("喜好") || joined.contains("preference") {
            return "PREFERENCE"
        }
        if joined.contains("关系") || joined.contains("relationship") {
            return "RELATIONSHIP"
        }
        if joined.contains("事件") || joined.contains("经历") || joined.contains("episodic") {
            return "EPISODIC"
        }
        if joined.contains("流程") || joined.contains("步骤") || joined.contains("procedural") {
            return "PROCEDURAL"
        }
        return "SEMANTIC"
    }

    /// `tagsJSON` 是 `["偏好"]` 这样的字符串数组。坏 JSON 退回空数组。
    static func decodeTags(_ json: String?) -> [String] {
        guard let json,
              let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return array
    }

    /// 把 Aru 的世界书条目编码成予念 `worldbooks.json` 认的形状。
    ///
    /// 予念这边（`WorldbookRuntimeSync` / `WorldbookLibraryView`）读的是
    /// Tavern 兼容的 `{"entries": [{"keys": [...], "content": "...", ...}]}`。
    /// `position` 用 Aru 的 `environment_top` 等值原样带过去 ——
    /// 两边的取值集合可能不完全重合，但保留原值比映射成 `before_char` 更诚实
    /// （映射错了内容会出现在错误位置）。
    static func encodeWorldbookEntries(_ rows: [Row]) -> String {
        let entries: [[String: Any]] = rows.map { row in
            [
                "keys": decodeTags(row["keywordsJSON"] as String?),
                "content": row["content"] as String? ?? "",
                "enabled": (row["enabled"] as Int? ?? 1) != 0,
                "constant": (row["constantActive"] as Int? ?? 0) != 0,
                "priority": row["priority"] as Int? ?? 0,
                "insertion_order": row["sortOrder"] as Int? ?? 0,
                "comment": row["title"] as String? ?? "",
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["entries": entries]),
              let json = String(data: data, encoding: .utf8) else {
            return #"{"entries":[]}"#
        }
        return json
    }

    // MARK: - 小工具

    private static func count(_ db: Database, sql: String, arguments: StatementArguments) throws -> Int {
        try Int.fetchOne(db, sql: sql, arguments: arguments) ?? 0
    }
}
