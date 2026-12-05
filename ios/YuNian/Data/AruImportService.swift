import Foundation
import GRDB

/// Aru 备份的**落库**（第 266 轮）。
///
/// 解析在 `AruBackup`，这里负责写进予念的表。
///
/// # 为什么整批一个事务
///
/// 一次导入会产生「1 个角色 + N 条消息 + M 条记忆 + K 本世界书」。
/// 分成多个事务的话，中途失败会留下**半个角色**：
/// 角色建好了、消息只进了一半、记忆一条没有 —— 而界面上没有任何标记
/// 能说明这次导入不完整，用户只能自己去数。
///
/// 所以除世界书（`WorldbookRepository.save` 自带事务）之外，
/// 角色 / 消息 / 记忆**全部在同一个写事务里**。
/// FTS 索引复用 `MessageRepository.upsertSearchIndex(_:messageId:searchContent:)` ——
/// 那个方法接受 `Database`，可以在本事务内部调用，分词口径不会分叉。
enum AruImportService {

    struct Outcome: Equatable {
        var companionId: Int64
        var messageCount: Int
        var memoryCount: Int
        var worldbookNames: [String]
    }

    enum Failure: Error, CustomStringConvertible, Equatable {
        case emptyCollaboratorName
        case noMessages

        var description: String {
            switch self {
            case .emptyCollaboratorName:
                return "这个协作者没有名字，予念的 `companions.name` 是 NOT NULL 列"
            case .noMessages:
                return "这个协作者没有可导入的消息"
            }
        }
    }

    /// 导入一个协作者。
    ///
    /// - Parameters:
    ///   - includeMemories: 是否导入条目记忆。
    ///   - includeWorldbooks: 是否导入世界书（**全局书，与协作者无关**，
    ///     所以只在导入第一个协作者时勾选；同名书整本覆盖）。
    static func `import`(
        backup: AruBackup,
        collaborator: AruBackup.CollaboratorPreview,
        includeMemories: Bool,
        includeWorldbooks: Bool,
        database: YuNianDatabase,
        messageRepository: MessageRepository,
        worldbookRepository: WorldbookRepository,
        deviceId: String = DeviceIdentity.deviceId
    ) throws -> Outcome {
        let name = collaborator.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure.emptyCollaboratorName }

        let messages = try backup.messages(for: collaborator.id)
        guard !messages.isEmpty else { throw Failure.noMessages }
        let memories = includeMemories ? try backup.memories(for: collaborator.id) : []

        let now = Int64(Date().timeIntervalSince1970 * 1000)

        // ── 一个事务：角色 + 消息 + 记忆 ──
        let companionId = try database.pool.write { db in
            try db.execute(sql: """
            INSERT INTO companions
              (name, personality, systemPrompt, intimacy, lorebookIdsJson, createdAt, updatedAt)
            VALUES (?,?,?,0,'[]',?,?)
            """, arguments: [
                name,
                // `personality` 是 NOT NULL 列，而 Aru 的 `collaborator` 表没有对应列 ——
                // 空串而不是编一句人设（编的会被引擎当成真实设定注入）
                "",
                collaborator.systemPrompt,
                collaborator.messageCount > 0 ? messages[0].timestampMs : now,
                now,
            ])
            let companionId = db.lastInsertedRowID

            for message in messages {
                try db.execute(sql: """
                INSERT INTO messages
                  (conversationId, conversationType, isFromUser, senderId, timestamp, type, fileFormat)
                VALUES (?,?,?,?,?,?,?)
                """, arguments: [
                    companionId, "chat", message.isFromUser ? 1 : 0,
                    0, message.timestampMs, "TEXT", "TEXT",
                ])
                let messageId = db.lastInsertedRowID

                try db.execute(sql: """
                INSERT OR REPLACE INTO message_bodies (messageId, content, searchContent, linkString)
                VALUES (?,?,?,'')
                """, arguments: [messageId, message.content, message.content])

                // 复用仓储的分词实现 —— 自己写一份会让导入的消息"搜不到"
                try messageRepository.upsertSearchIndex(
                    db, messageId: messageId, searchContent: message.content
                )
            }

            for memory in memories {
                try db.execute(sql: """
                INSERT INTO unified_memories
                  (memoryType, scope, source, content, summary, confidence, importance,
                   sourceId, createdAt, updatedAt, lastAccessedAt, observedAt, expiresAt,
                   temporalAnchor, accessCount, tags, isDeleted, version, deviceId)
                VALUES (?,?,?,?,'',1.0,0.5,?,?,?,?,?,NULL,'',1,?,0,1,?)
                """, arguments: [
                    memory.memoryType,
                    "COMPANION",
                    // 来源标成 IMPORT 而不是 CHAT —— 这条不是对话里推出来的
                    "IMPORT",
                    memory.content,
                    companionId,
                    memory.timestampMs,
                    memory.timestampMs,
                    memory.timestampMs,
                    memory.timestampMs,
                    Self.encodeTags(memory.tags),
                    deviceId,
                ])
            }

            return companionId
        }

        // ── 世界书（每本自带事务）──
        //
        // 放在后面：世界书是**全局**的，与本次导入的角色无关。
        // 万一它失败，前面已经写进去的角色和消息仍然有效（只是少了几本书），
        // 比「整批回滚、用户白等」更合理 —— 而且界面会报出具体错误。
        var worldbookNames: [String] = []
        if includeWorldbooks {
            for book in try backup.worldbooks() {
                // 同名整本覆盖（与「角色卡导入」同一语义）
                _ = try worldbookRepository.save(
                    name: book.name,
                    json: book.entriesJSON,
                    companionId: nil
                )
                worldbookNames.append(book.name)
            }
        }

        return Outcome(
            companionId: companionId,
            messageCount: messages.count,
            memoryCount: memories.count,
            worldbookNames: worldbookNames
        )
    }

    /// 予念 `unified_memories.tags` 是逗号分隔的纯文本（不是 JSON）——
    /// 与 Rust 侧 `memory_selector` 的解析一致。
    static func encodeTags(_ tags: [String]) -> String {
        tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ",")
    }
}
