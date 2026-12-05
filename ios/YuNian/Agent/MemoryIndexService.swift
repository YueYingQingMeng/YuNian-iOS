import Foundation
import GRDB

/// 记忆向量索引（第 268 轮）。
///
/// # 它补的是一条**断掉的**路径
///
/// 语义召回需要的三样东西一直都在：
/// - `unified_memories.embedding` 列（BLOB）
/// - Rust `memory_selector::rank_memory` 的余弦相似度
/// - 查询侧的 `EmbeddingClient`（`AgentStores.embedText`）
///
/// 唯独**没有人给记忆本身算过向量** —— 全仓唯一写 `embedding` 的地方是测试。
/// 也就是说 `rank_memory` 里那个 `sem` 分量对真实数据恒为 0，
/// 语义召回实际退化成纯关键词匹配，而且**看不出哪里不对**。
///
/// 这个服务就是那个缺失的索引构建器。
///
/// # 为什么状态不做成持久化的六态
///
/// Aru 有「等待/运行/优化/暂停/失败/部分」六态，靠专门的表记录。
/// 予念的 schema 是**跨端共享的禁区**，加不了表；
/// 而状态本身完全可以**算出来**：总数减已索引数 = 待索引数。
/// 失败不落库（下次重试即可），只保留本次运行的最后一个错误给人看。
/// 少一张表，就少一处需要两端同步的状态。
enum MemoryIndexService {

    // MARK: - 状态

    struct Status: Equatable {
        /// 参与索引的记忆条数（未删除、未过期、有正文）。
        var total: Int
        /// 已经有 embedding 的条数。
        var indexed: Int
        /// 向量线路是否可用。
        var routeReady: Bool
        /// 线路摘要（`OPENAI / text-embedding-3-small`），供界面显示。
        var routeSummary: String

        var pending: Int { max(0, total - indexed) }
        /// 全部索引完 = 空闲；否则还有活要干。
        var isComplete: Bool { pending == 0 }

        static let empty = Status(total: 0, indexed: 0, routeReady: false, routeSummary: "未配置")
    }

    struct PendingMemory: Equatable {
        var id: Int64
        var content: String
    }

    struct Outcome: Equatable {
        var attempted: Int
        var succeeded: Int
        var failed: Int
        var lastError: String?

        static let none = Outcome(attempted: 0, succeeded: 0, failed: 0, lastError: nil)
    }

    // MARK: - 查询

    /// 当前索引状态。
    ///
    /// 过滤条件与 Rust `MemoryStore.listMemories` 同口径
    /// （`isDeleted = 0` + 未过期），否则界面会显示一个"永远差几条"的进度。
    static func status(database: YuNianDatabase,
                       now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> Status {
        let route = EmbeddingClient.resolveRoute(database: database)

        return try database.pool.read { db in
            let total = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM unified_memories
            WHERE isDeleted = 0
              AND (expiresAt IS NULL OR expiresAt > ?)
              AND TRIM(content) != ''
            """, arguments: [now]) ?? 0

            let indexed = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM unified_memories
            WHERE isDeleted = 0
              AND (expiresAt IS NULL OR expiresAt > ?)
              AND TRIM(content) != ''
              AND embedding IS NOT NULL
            """, arguments: [now]) ?? 0

            return Status(
                total: total,
                indexed: indexed,
                routeReady: route != nil,
                routeSummary: route.map { "\($0.provider) / \($0.model)" } ?? "未配置"
            )
        }
    }

    /// 取一批还没有向量的记忆。
    ///
    /// 按 `observedAt` **升序**：先索引老的。
    /// 理由是老的记忆被召回的概率更低（有衰减），先补它们性价比最低 ——
    /// 但反过来先索引新的话，一次跑不完时老记忆会永远排在队尾。
    /// 这里选升序，配合"每次跑一批"的用法，最终都会覆盖到。
    static func pending(database: YuNianDatabase,
                        limit: Int = 32,
                        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> [PendingMemory] {
        try database.pool.read { db in
            try Row.fetchAll(db, sql: """
            SELECT id, content FROM unified_memories
            WHERE isDeleted = 0
              AND (expiresAt IS NULL OR expiresAt > ?)
              AND TRIM(content) != ''
              AND embedding IS NULL
            ORDER BY observedAt ASC, id ASC
            LIMIT ?
            """, arguments: [now, limit])
                .map { PendingMemory(id: $0["id"] ?? 0, content: $0["content"] ?? "") }
        }
    }

    // MARK: - 写入

    /// 存一条记忆的向量。
    ///
    /// 编码是**小端 Float32 裸字节** —— 与 `AgentStores.littleEndianFloats`
    /// 逐字节对应。格式错了不会报错，只会让相似度算出一堆垃圾，所以两边
    /// 必须共用同一个约定（有单测钉住）。
    static func store(embedding: [Float],
                      for id: Int64,
                      model: String,
                      database: YuNianDatabase) throws {
        let blob = encode(embedding)
        try database.pool.write { db in
            try db.execute(sql: """
            UPDATE unified_memories
            SET embedding = ?, embeddingModel = ?, updatedAt = ?
            WHERE id = ?
            """, arguments: [
                blob, model, Int64(Date().timeIntervalSince1970 * 1000), id,
            ])
        }
    }

    /// `[Float]` → 小端 Float32 裸字节。
    static func encode(_ floats: [Float]) -> Data {
        var data = Data(capacity: floats.count * 4)
        for value in floats {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        return data
    }

    // MARK: - 跑索引

    /// 索引一批。**同步阻塞**（`embedSync` 会等网络），
    /// 调用方必须放到后台队列，绝不能在主线程上跑。
    ///
    /// - Returns: 本批的成败统计。失败不抛错 —— 一条失败不该中断整批，
    ///   否则一条坏数据会让后面所有记忆永远索引不上。
    static func runBatch(database: YuNianDatabase,
                         limit: Int = 32) -> Outcome {
        guard let route = EmbeddingClient.resolveRoute(database: database) else {
            return Outcome(attempted: 0, succeeded: 0, failed: 0,
                           lastError: "向量线路没配：去「我 → 用途线路 → 向量嵌入」选一条")
        }

        let batch: [PendingMemory]
        do {
            batch = try pending(database: database, limit: limit)
        } catch {
            return Outcome(attempted: 0, succeeded: 0, failed: 0,
                           lastError: "读取待索引记忆失败：\(error.localizedDescription)")
        }

        var succeeded = 0
        var failed = 0
        var lastError: String?

        for memory in batch {
            let request = EmbeddingClient.Request(
                baseUrl: route.baseUrl,
                apiKey: route.apiKey,
                model: route.model,
                provider: route.provider,
                text: memory.content
            )
            do {
                let vector = try EmbeddingClient().embedSync(request)
                guard !vector.isEmpty else {
                    failed += 1
                    lastError = "返回了空向量"
                    continue
                }
                try store(embedding: vector, for: memory.id, model: route.model, database: database)
                succeeded += 1
            } catch let error as EmbeddingClient.EmbeddingError {
                failed += 1
                lastError = error.message
            } catch {
                failed += 1
                lastError = error.localizedDescription
            }
        }

        return Outcome(attempted: batch.count, succeeded: succeeded,
                       failed: failed, lastError: lastError)
    }
}
