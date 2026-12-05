import GRDB
import XCTest

/// 记忆向量索引（第 268 轮）。
///
/// ## 这套测试要挡住的三类错
///
/// 1. **向量字节序错了**：`AgentStores.littleEndianFloats` 按小端 Float32 读。
///    写成大端不会报错，只会让余弦相似度算出一堆垃圾 —— 而且**看起来像正常工作**。
/// 2. **进度口径与 Rust 不一致**：`status` 若不过滤已删除/已过期/空正文，
///    界面会显示一个"永远差几条"的待索引数。
/// 3. **一条坏数据中断整批**：`runBatch` 必须逐条容错，
///    否则一条脏内容会让后面所有记忆永远索引不上。
@testable import YuNian
final class MemoryIndexTests: XCTestCase {

    private func makeDatabase() throws -> (YuNianDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mind_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (database, dir)
    }

    @discardableResult
    private func insertMemory(_ database: YuNianDatabase,
                              content: String,
                              isDeleted: Bool = false,
                              expiresAt: Int64? = nil,
                              observedAt: Int64 = 1_000,
                              embedding: [Float]? = nil) throws -> Int64 {
        try database.pool.write { db in
            try db.execute(sql: """
            INSERT INTO unified_memories
              (memoryType, scope, source, content, summary, confidence, importance,
               sourceId, createdAt, updatedAt, lastAccessedAt, observedAt, expiresAt,
               temporalAnchor, accessCount, tags, isDeleted, version, deviceId, embedding)
            VALUES ('SEMANTIC','COMPANION','CHAT',?,'',1.0,0.5,1,?,?,?,?,?,'',1,'',?,1,'test',?)
            """, arguments: [
                content, observedAt, observedAt, observedAt, observedAt, expiresAt,
                isDeleted ? 1 : 0,
                embedding.map { MemoryIndexService.encode($0) },
            ])
            return db.lastInsertedRowID
        }
    }

    // MARK: - 字节序

    /// 金标字节：小端 Float32。
    ///
    /// `1.0` 的 IEEE754 是 `0x3F800000`，小端落盘是 `00 00 80 3F`。
    /// 写成大端会得到 `3F 80 00 00` —— 不报错，但读出来是 4.6e-41 之类的垃圾。
    func testEncodeIsLittleEndianFloat32() {
        XCTAssertEqual(Array(MemoryIndexService.encode([1.0])), [0x00, 0x00, 0x80, 0x3F])
        XCTAssertEqual(Array(MemoryIndexService.encode([0.5])), [0x00, 0x00, 0x00, 0x3F])
        XCTAssertEqual(Array(MemoryIndexService.encode([-2.0])), [0x00, 0x00, 0x00, 0xC0])
    }

    func testEncodeEmptyIsEmpty() {
        XCTAssertTrue(MemoryIndexService.encode([]).isEmpty)
    }

    /// 与 `AgentStores.littleEndianFloats` 的读法逐字节对齐（往返一致）。
    func testEncodeRoundTripsThroughLittleEndianDecoder() {
        let original: [Float] = [0.1, -0.25, 3.5, 1e-6]
        let blob = MemoryIndexService.encode(original)
        XCTAssertEqual(blob.count, original.count * 4)

        var decoded = [Float](repeating: 0, count: original.count)
        _ = decoded.withUnsafeMutableBytes { target in
            blob.copyBytes(to: target, count: blob.count)
        }
        decoded = decoded.map { Float(bitPattern: UInt32(littleEndian: $0.bitPattern)) }
        XCTAssertEqual(decoded, original)
    }

    // MARK: - 状态口径

    /// 计数必须排除：已删除、已过期、空正文。
    /// 少排除任何一条，界面都会显示"永远差几条"。
    func testStatusExcludesDeletedExpiredAndEmpty() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "正常记忆")
        try insertMemory(database, content: "已删除", isDeleted: true)
        try insertMemory(database, content: "已过期", expiresAt: 500)
        try insertMemory(database, content: "   ")

        let status = try MemoryIndexService.status(database: database, now: 1_000)
        XCTAssertEqual(status.total, 1, "只有「正常记忆」算数")
        XCTAssertEqual(status.indexed, 0)
        XCTAssertEqual(status.pending, 1)
    }

    func testStatusCountsIndexed() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "已索引", embedding: [1.0, 0.0])
        try insertMemory(database, content: "待索引")

        let status = try MemoryIndexService.status(database: database, now: 1_000)
        XCTAssertEqual(status.total, 2)
        XCTAssertEqual(status.indexed, 1)
        XCTAssertEqual(status.pending, 1)
        XCTAssertFalse(status.isComplete)
    }

    func testStatusIsCompleteWhenNothingPending() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "已索引", embedding: [1.0])

        let status = try MemoryIndexService.status(database: database, now: 1_000)
        XCTAssertTrue(status.isComplete)
    }

    /// 没有向量线路时 `routeReady` 必须是 false —— 界面据此禁用按钮，
    /// 而不是让用户点了才看到失败。
    func testStatusReportsRouteNotReady() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let status = try MemoryIndexService.status(database: database, now: 1_000)
        XCTAssertFalse(status.routeReady)
        XCTAssertEqual(status.routeSummary, "未配置")
    }

    // MARK: - 待索引队列

    func testPendingReturnsOnlyMissingEmbeddings() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "有向量", observedAt: 1, embedding: [1.0])
        try insertMemory(database, content: "没向量", observedAt: 2)
        try insertMemory(database, content: "已删除", isDeleted: true, observedAt: 3)
        try insertMemory(database, content: "已过期", expiresAt: 500, observedAt: 4)

        let pending = try MemoryIndexService.pending(database: database, limit: 10, now: 1_000)
        XCTAssertEqual(pending.map(\.content), ["没向量"])
    }

    /// 按 `observedAt` 升序 —— 一次跑不完时顺序必须稳定，
    /// 否则每次点「开始索引」都可能漏掉同一批。
    func testPendingIsOrderedByObservedAt() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "第三条", observedAt: 300)
        try insertMemory(database, content: "第一条", observedAt: 100)
        try insertMemory(database, content: "第二条", observedAt: 200)

        let pending = try MemoryIndexService.pending(database: database, limit: 10, now: 1_000)
        XCTAssertEqual(pending.map(\.content), ["第一条", "第二条", "第三条"])
    }

    func testPendingRespectsLimit() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        for index in 0..<5 {
            try insertMemory(database, content: "记忆 \(index)", observedAt: Int64(index))
        }

        let pending = try MemoryIndexService.pending(database: database, limit: 2, now: 1_000)
        XCTAssertEqual(pending.count, 2)
    }

    // MARK: - 写入

    func testStoreWritesEmbeddingAndModel() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let id = try insertMemory(database, content: "要索引的")
        try MemoryIndexService.store(embedding: [0.5, -1.0], for: id,
                                     model: "text-embedding-3-small", database: database)

        let row = try database.pool.read { db in
            try Row.fetchOne(db, sql: """
            SELECT embedding, embeddingModel FROM unified_memories WHERE id = ?
            """, arguments: [id])
        }
        let blob: Data? = row?["embedding"]
        XCTAssertEqual(blob.map { Array($0) }, [0x00, 0x00, 0x00, 0x3F, 0x00, 0x00, 0x80, 0xBF])
        XCTAssertEqual(row?["embeddingModel"] as String?, "text-embedding-3-small")
    }

    // MARK: - 失败路径

    /// 没有向量线路时 `runBatch` **不抛错**，返回一个带人话的错误。
    /// 抛错会让上层要么崩、要么写一堆 catch；这里选择"如实报告"。
    func testRunBatchWithoutRouteReportsHumanError() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "待索引")

        let outcome = MemoryIndexService.runBatch(database: database, limit: 10)
        XCTAssertEqual(outcome.attempted, 0)
        XCTAssertEqual(outcome.succeeded, 0)
        let message = try XCTUnwrap(outcome.lastError)
        XCTAssertTrue(message.contains("向量线路"), "错误要说清怎么办：\(message)")
    }

    /// 没有待索引项时不该发任何请求。
    func testRunBatchWithNothingPendingIsNoOp() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertMemory(database, content: "已索引", embedding: [1.0])

        let outcome = MemoryIndexService.runBatch(database: database, limit: 10)
        XCTAssertEqual(outcome.attempted, 0)
        XCTAssertEqual(outcome.succeeded, 0)
    }
}
