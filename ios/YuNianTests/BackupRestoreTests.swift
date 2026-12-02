import XCTest
import GRDB
@testable import YuNian

/// 覆盖式恢复（`BackupRestorer`，BACKLOG B8）。
///
/// ## 守什么
/// 恢复是**破坏性**操作：先清空本机 11 张表，再写入备份。
/// 它此前**没有任何测试**（逻辑还住在视图文件里）。
/// 这里锁三条：
/// 1. 成功路径：数据真的被替换、消息正文与 FTS 一起重建；
/// 2. **中途失败必须整体回滚** —— 不能出现「清了一半、写了一半」；
/// 3. 不是予念备份的 JSON 必须被拒绝，且**一个字节都不动**。
final class BackupRestoreTests: XCTestCase {

    private var dir: URL!
    private var db: YuNianDatabase!

    override func setUpWithError() throws {
        try super.setUpWithError()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("restore_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        db = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
        db = nil
        try super.tearDownWithError()
    }

    // MARK: - 夹具

    private func seedCompanion(_ db: YuNianDatabase, id: Int64, name: String) throws {
        try db.pool.write { d in
            try d.execute(sql: """
                INSERT INTO companions
                  (id, name, age, personality, tags, intimacy, lorebookIdsJson, createdAt, updatedAt)
                VALUES (?, ?, 20, '温柔', '[]', 0, '[]', 1000, 2000)
                """, arguments: [id, name])
        }
    }

    private func seedMessage(_ db: YuNianDatabase, id: Int64, content: String) throws {
        try db.pool.write { d in
            try d.execute(sql: """
                INSERT INTO messages
                  (id, conversationId, conversationType, isFromUser, senderId,
                   timestamp, type, fileFormat)
                VALUES (?, 1, 'chat', 1, 0, 1000, 'TEXT', '')
                """, arguments: [id])
            try d.execute(sql: """
                INSERT INTO message_bodies (messageId, content, searchContent, linkString)
                VALUES (?, ?, ?, '')
                """, arguments: [id, content, content])
            try MessageRepository(database: db)
                .upsertSearchIndex(d, messageId: id, searchContent: content)
        }
    }

    /// 用导出器生成一份真实形态的明文（最接近用户会拿到的东西）。
    private func makePlaintext() throws -> Data {
        let srcDir = dir.appendingPathComponent("src_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: srcDir) }
        let src = try YuNianDatabase(databaseURL: srcDir.appendingPathComponent("yunian_database"))
        try seedCompanion(src, id: 1, name: "小念")
        try seedMessage(src, id: 11, content: "备份里的消息")
        return try BackupExporter.makePlaintextJSON(database: src)
    }

    // MARK: - 成功路径

    func testRestoreReplacesDataAndRebuildsFTS() throws {
        // 目标库先有一份"将被覆盖"的数据
        try seedCompanion(db, id: 9, name: "旧角色")
        let plaintext = try makePlaintext()

        let outcome = try BackupRestorer.restore(plaintext: plaintext, database: db)
        XCTAssertEqual(outcome.totalRestored, 2, "伴侣 + 消息")
        XCTAssertGreaterThan(outcome.wipedRows, 0)

        let companions = try db.pool.read { d in
            try Row.fetchAll(d, sql: "SELECT id, name FROM companions ORDER BY id")
        }
        XCTAssertEqual(companions.count, 1)
        XCTAssertEqual(companions.first?["id"] as Int64?, 1)
        XCTAssertEqual(companions.first?["name"] as String?, "小念")
        XCTAssertNil(companions.first(where: { ($0["id"] as Int64?) == 9 }),
                     "旧角色的行应被清空")

        let body = try db.pool.read { d in
            try String.fetchOne(d, sql: "SELECT content FROM message_bodies WHERE messageId = 11")
        }
        XCTAssertEqual(body, "备份里的消息", "消息正文要一起恢复")

        let fts = try db.pool.read { d in
            try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM message_search_index") ?? 0
        }
        XCTAssertGreaterThan(fts, 0, "FTS 索引要一起重建，否则恢复出的消息搜不到")
    }

    // MARK: - 失败回滚

    /// 中途违反主键约束 → 整个事务必须回滚，**原始数据保持原样**。
    func testRestoreRollsBackAtomicallyOnMidwayFailure() throws {
        try seedCompanion(db, id: 9, name: "必须留下")

        // 两行同一个 id：第一行插入成功、第二行触发 UNIQUE 约束。
        let broken: [String: Any] = [
            "companions": [
                ["id": 1, "name": "A", "personality": "p", "intimacy": 0,
                 "createdAt": 1000, "updatedAt": 2000],
                ["id": 1, "name": "B", "personality": "p", "intimacy": 0,
                 "createdAt": 1000, "updatedAt": 2000],
            ],
        ]
        let plaintext = try JSONSerialization.data(withJSONObject: broken)

        XCTAssertThrowsError(try BackupRestorer.restore(plaintext: plaintext, database: db))

        // 回滚后：清空没发生、插入也没留下
        let rows = try db.pool.read { d in
            try Row.fetchAll(d, sql: "SELECT id, name FROM companions ORDER BY id")
        }
        XCTAssertEqual(rows.count, 1, "失败后不应清空原始数据")
        XCTAssertEqual(rows.first?["id"] as Int64?, 9)
        XCTAssertEqual(rows.first?["name"] as String?, "必须留下")
    }

    /// 不是予念备份的 JSON（只有未知分区）必须被拒绝，且不碰数据。
    func testRestoreRejectsUnknownSections() throws {
        try seedCompanion(db, id: 9, name: "不能被清掉")
        let notABackup = try JSONSerialization.data(withJSONObject: ["foo": [1, 2, 3]])

        XCTAssertThrowsError(try BackupRestorer.restore(plaintext: notABackup, database: db)) { error in
            XCTAssertEqual(error as? BackupRestorer.RestoreError, .badSections)
        }
        let count = try db.pool.read { d in
            try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM companions") ?? 0
        }
        XCTAssertEqual(count, 1, "拒绝时一个字节都不能动")
    }

    // MARK: - 概要

    func testSummarizeCountsSections() throws {
        let plaintext = try makePlaintext()
        let summary = try XCTUnwrap(
            BackupRestorer.summarize(plaintext: plaintext, fileBytes: plaintext.count)
        )
        XCTAssertEqual(summary.sectionCounts["companions"], 1)
        XCTAssertEqual(summary.sectionCounts["chatMessages"], 1)
        XCTAssertTrue(summary.confirmMessage.contains("伴侣"), "概要要给用户看得懂的分区名")
    }

    func testSummarizeRejectsUnknownJSON() throws {
        let data = try JSONSerialization.data(withJSONObject: ["foo": []])
        XCTAssertNil(BackupRestorer.summarize(plaintext: data, fileBytes: data.count))
    }
}
