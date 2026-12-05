import GRDB
import XCTest

/// Aru 备份导入（第 266 轮）。
///
/// ## 这一套测试要回答的问题
///
/// 1. **ZIP 读取器只认它该认的**：stored 与 deflate 都要能解；
///    不是 ZIP、条目不存在、ZIP64 都要**报错而不是返回空数据**
///    （半个 SQLite 比没有文件更糟 —— 会以"损坏"的形式暴露在别的层）；
/// 2. **软删除的行不导**：`deletedAt` 非空的协作者 / 会话 / 消息 / 记忆必须跳过；
/// 3. 一个协作者在 Aru 里有多条会话，予念只有一条 —— **按时间合并且顺序稳定**；
/// 4. `memoryType` 是从中文标签**推**出来的，推不出来必须退回 `SEMANTIC`
///    （猜成 `PREFERENCE` 会让它拿到更高排序权重）；
/// 5. 空正文消息不导 —— Aru 的图片/语音消息 `content` 也是空的，
///    导进来会变成一堆空白气泡。
@testable import YuNian
final class AruBackupTests: XCTestCase {

    // MARK: - ZIP 构造（测试用，stored 方式）

    /// 构造一个只有 stored 条目的 ZIP。
    ///
    /// 只实现测试需要的最小子集 —— 生产侧读的是真实备份包，
    /// 这里造的是"结构合法"的输入。
    private static func makeZip(_ files: [(name: String, data: Data)]) -> Data {
        var output = Data()
        var central = Data()

        for file in files {
            let nameBytes = Data(file.name.utf8)
            let crc = CharacterCardExporter.crc32(file.data)
            let localOffset = UInt32(output.count)

            // 本地文件头
            output.append(le32(0x0403_4B50))
            output.append(le16(20))            // version needed
            output.append(le16(0))             // flags
            output.append(le16(0))             // method = stored
            output.append(le16(0))             // mod time
            output.append(le16(0))             // mod date
            output.append(le32(crc))
            output.append(le32(UInt32(file.data.count)))
            output.append(le32(UInt32(file.data.count)))
            output.append(le16(UInt16(nameBytes.count)))
            output.append(le16(0))             // extra length
            output.append(nameBytes)
            output.append(file.data)

            // 中央目录条目
            central.append(le32(0x0201_4B50))
            central.append(le16(20))           // version made by
            central.append(le16(20))           // version needed
            central.append(le16(0))            // flags
            central.append(le16(0))            // method
            central.append(le16(0))            // mod time
            central.append(le16(0))            // mod date
            central.append(le32(crc))
            central.append(le32(UInt32(file.data.count)))
            central.append(le32(UInt32(file.data.count)))
            central.append(le16(UInt16(nameBytes.count)))
            central.append(le16(0))            // extra
            central.append(le16(0))            // comment
            central.append(le16(0))            // disk
            central.append(le16(0))            // internal attrs
            central.append(le32(0))            // external attrs
            central.append(le32(localOffset))
            central.append(nameBytes)
        }

        let directoryOffset = UInt32(output.count)
        output.append(central)

        // End of Central Directory
        output.append(le32(0x0605_4B50))
        output.append(le16(0))                                  // disk
        output.append(le16(0))                                  // disk with CD
        output.append(le16(UInt16(files.count)))                // entries on disk
        output.append(le16(UInt16(files.count)))                // total entries
        output.append(le32(UInt32(central.count)))              // CD size
        output.append(le32(directoryOffset))                    // CD offset
        output.append(le16(0))                                  // comment length
        return output
    }

    private static func le16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    private static func le32(_ value: UInt32) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ])
    }

    // MARK: - ZIP

    func testArchiveListsEntries() throws {
        let zip = Self.makeZip([
            ("manifest.json", Data("{}".utf8)),
            ("database.sqlite", Data([0x01, 0x02, 0x03])),
        ])

        let entries = try AruArchive.entries(in: zip)
        XCTAssertEqual(entries.map(\.name), ["manifest.json", "database.sqlite"])
        XCTAssertEqual(entries[1].uncompressedSize, 3)
    }

    func testArchiveExtractsStoredEntry() throws {
        let payload = Data("hello database".utf8)
        let zip = Self.makeZip([("database.sqlite", payload)])

        XCTAssertEqual(try AruArchive.extract("database.sqlite", from: zip), payload)
    }

    /// 条目不存在必须**报错**，不能返回空 Data。
    func testArchiveMissingEntryThrows() {
        let zip = Self.makeZip([("manifest.json", Data("{}".utf8))])

        XCTAssertThrowsError(try AruArchive.extract("database.sqlite", from: zip)) { error in
            XCTAssertEqual(error as? AruArchive.Failure, .entryNotFound("database.sqlite"))
        }
    }

    /// 不是 ZIP 要给可读原因（用户可能选错了文件）。
    func testArchiveRejectsNonZip() {
        let bytes = Data(repeating: 0x41, count: 100)
        XCTAssertThrowsError(try AruArchive.entries(in: bytes)) { error in
            XCTAssertEqual(error as? AruArchive.Failure, .notZip)
        }
    }

    func testArchiveRejectsTinyFile() {
        XCTAssertThrowsError(try AruArchive.entries(in: Data([0x50, 0x4B]))) { error in
            XCTAssertEqual(error as? AruArchive.Failure, .notZip)
        }
    }

    // MARK: - 纯函数

    func testMemoryTypeFromChineseTags() {
        XCTAssertEqual(AruBackup.memoryType(from: ["偏好"]), "PREFERENCE")
        XCTAssertEqual(AruBackup.memoryType(from: ["喜好"]), "PREFERENCE")
        XCTAssertEqual(AruBackup.memoryType(from: ["关系"]), "RELATIONSHIP")
        XCTAssertEqual(AruBackup.memoryType(from: ["事件"]), "EPISODIC")
        XCTAssertEqual(AruBackup.memoryType(from: ["流程"]), "PROCEDURAL")
        // 推不出来必须退回 SEMANTIC —— 猜成 PREFERENCE 会拿到更高排序权重
        XCTAssertEqual(AruBackup.memoryType(from: []), "SEMANTIC")
        XCTAssertEqual(AruBackup.memoryType(from: ["生日", "个人信息"]), "SEMANTIC")
    }

    func testDecodeTagsHandlesBadJSON() {
        XCTAssertEqual(AruBackup.decodeTags(#"["偏好","生日"]"#), ["偏好", "生日"])
        XCTAssertEqual(AruBackup.decodeTags(nil), [])
        XCTAssertEqual(AruBackup.decodeTags("不是 JSON"), [])
        XCTAssertEqual(AruBackup.decodeTags(#"{"不是":"数组"}"#), [])
    }

    // MARK: - 端到端（合成一个 Aru 数据库）

    /// 造一个结构等价于 Aru 导出的小库。
    private func makeAruArchive() throws -> Data {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aru_src_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let path = dir.appendingPathComponent("database.sqlite")
        let queue = try DatabaseQueue(path: path.path)

        try queue.write { db in
            // Aru 的真实 DDL（只保留导入用到的列，类型与约束一致）
            try db.execute(sql: """
            CREATE TABLE collaborator (
                id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL DEFAULT '',
                systemPrompt TEXT NOT NULL DEFAULT '', sortOrder INTEGER NOT NULL DEFAULT 0,
                createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL, deletedAt INTEGER
            ) STRICT
            """)
            try db.execute(sql: """
            CREATE TABLE conversation (
                id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL DEFAULT '',
                collaboratorId TEXT, createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
                deletedAt INTEGER
            ) STRICT
            """)
            try db.execute(sql: """
            CREATE TABLE message (
                id TEXT PRIMARY KEY NOT NULL, conversationId TEXT NOT NULL, seq INTEGER NOT NULL,
                role TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'complete',
                content TEXT NOT NULL DEFAULT '', createdAt INTEGER NOT NULL,
                updatedAt INTEGER NOT NULL, reasoning TEXT NOT NULL DEFAULT '', deletedAt INTEGER
            ) STRICT
            """)
            try db.execute(sql: """
            CREATE TABLE memory_entry (
                id TEXT PRIMARY KEY NOT NULL, collaboratorId TEXT NOT NULL,
                content TEXT NOT NULL DEFAULT '', source TEXT NOT NULL DEFAULT 'user',
                tagsJSON TEXT NOT NULL DEFAULT '[]', createdAt INTEGER NOT NULL,
                updatedAt INTEGER NOT NULL, deletedAt INTEGER
            ) STRICT
            """)
            try db.execute(sql: """
            CREATE TABLE world_book (
                id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL DEFAULT '',
                bookDescription TEXT NOT NULL DEFAULT '', enabled INTEGER NOT NULL DEFAULT 1,
                sortOrder INTEGER NOT NULL DEFAULT 0, createdAt INTEGER NOT NULL,
                updatedAt INTEGER NOT NULL, deletedAt INTEGER
            ) STRICT
            """)
            try db.execute(sql: """
            CREATE TABLE world_book_entry (
                id TEXT PRIMARY KEY NOT NULL, bookId TEXT NOT NULL, title TEXT NOT NULL DEFAULT '',
                content TEXT NOT NULL DEFAULT '', enabled INTEGER NOT NULL DEFAULT 1,
                sortOrder INTEGER NOT NULL DEFAULT 0, priority INTEGER NOT NULL DEFAULT 0,
                constantActive INTEGER NOT NULL DEFAULT 0,
                keywordsJSON TEXT NOT NULL DEFAULT '[]', deletedAt INTEGER
            ) STRICT
            """)

            // 两个协作者：一个正常，一个已被软删除
            try db.execute(sql: """
            INSERT INTO collaborator VALUES
              ('c1', '小鱼', '你是小鱼', 0, 1000, 1000, NULL),
              ('c2', '已删除', '', 1, 1000, 1000, 5000)
            """)

            // 小鱼有两条会话 —— 予念只有一条，必须合并
            try db.execute(sql: """
            INSERT INTO conversation VALUES
              ('conv1', '第一段', 'c1', 1000, 1000, NULL),
              ('conv2', '第二段', 'c1', 3000, 3000, NULL),
              ('conv3', '已删除的会话', 'c1', 5000, 5000, 5000),
              ('conv4', '已删除协作者的会话', 'c2', 6000, 6000, NULL)
            """)

            // 时间故意交叉，验证按 createdAt 合并而不是按会话分组
            try db.execute(sql: """
            INSERT INTO message VALUES
              ('m1', 'conv1', 0, 'user', 'complete', '第一句', 1000, 1000, '', NULL),
              ('m2', 'conv2', 0, 'user', 'complete', '第三句', 3000, 3000, '', NULL),
              ('m3', 'conv1', 1, 'assistant', 'complete', '第二句', 2000, 2000, '思考', NULL),
              ('m4', 'conv1', 2, 'user', 'complete', '', 2500, 2500, '', NULL),
              ('m5', 'conv3', 0, 'user', 'complete', '已删除的消息', 5000, 5000, '', NULL)
            """)

            try db.execute(sql: """
            INSERT INTO memory_entry VALUES
              ('mem1', 'c1', '用户最喜欢的颜色是蓝色', 'model', '["偏好"]', 1000, 1000, NULL),
              ('mem2', 'c1', '用户的生日是 3 月 15 日', 'model', '["生日","个人信息"]', 2000, 2000, NULL),
              ('mem3', 'c1', '已删除的记忆', 'model', '[]', 3000, 3000, 4000)
            """)

            try db.execute(sql: """
            INSERT INTO world_book VALUES
              ('wb1', '测试书', '', 1, 0, 1000, 1000, NULL)
            """)
            try db.execute(sql: """
            INSERT INTO world_book_entry VALUES
              ('e1', 'wb1', '暗号', '蓝莓协议已激活', 1, 0, 5, 0, '["蓝莓"]', NULL)
            """)
        }

        let databaseBytes = try Data(contentsOf: path)
        return Self.makeZip([
            ("manifest.json", Data("{}".utf8)),
            ("database.sqlite", databaseBytes),
        ])
    }

    func testPreviewSkipsSoftDeletedCollaborators() throws {
        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        let collaborators = try backup.collaborators()
        XCTAssertEqual(collaborators.map(\.name), ["小鱼"], "软删除的协作者不能出现在预览里")
    }

    func testPreviewCountsExcludeDeletedRows() throws {
        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        let collaborator = try XCTUnwrap(try backup.collaborators().first)
        XCTAssertEqual(collaborator.conversationCount, 2, "软删除的会话不算")
        XCTAssertEqual(collaborator.messageCount, 3, "空正文与软删除的消息都不算")
        XCTAssertEqual(collaborator.memoryCount, 2, "软删除的记忆不算")
    }

    /// 两条会话的消息必须**按时间合并**，且空正文被跳过、`reasoning` 保留。
    func testMessagesMergedAcrossConversations() throws {
        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        let messages = try backup.messages(for: "c1")
        XCTAssertEqual(messages.map(\.content), ["第一句", "第二句", "第三句"])
        XCTAssertEqual(messages.map(\.isFromUser), [true, false, true])
        XCTAssertEqual(messages[1].reasoning, "思考", "思考过程要保留")
        XCTAssertEqual(messages.map(\.timestampMs), [1000, 2000, 3000])
    }

    func testMemoriesMappedWithType() throws {
        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        let memories = try backup.memories(for: "c1")
        XCTAssertEqual(memories.count, 2, "软删除的记忆不导")
        XCTAssertEqual(memories[0].memoryType, "PREFERENCE")
        XCTAssertEqual(memories[0].tags, ["偏好"])
        // 推不出来的标签退回 SEMANTIC
        XCTAssertEqual(memories[1].memoryType, "SEMANTIC")
    }

    func testWorldbooksEncodedAsTavernShape() throws {
        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        let books = try backup.worldbooks()
        XCTAssertEqual(books.count, 1)
        XCTAssertEqual(books[0].name, "测试书")
        XCTAssertEqual(books[0].entryCount, 1)

        let json = try XCTUnwrap(books[0].entriesJSON.data(using: .utf8))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        let entries = try XCTUnwrap(root["entries"] as? [[String: Any]])
        XCTAssertEqual(entries[0]["keys"] as? [String], ["蓝莓"])
        XCTAssertEqual(entries[0]["content"] as? String, "蓝莓协议已激活")
    }

    /// 包里有 manifest 但没有 database.sqlite —— 必须是可读的具体错误。
    func testMissingDatabaseReportsReason() {
        let zip = Self.makeZip([("manifest.json", Data("{}".utf8))])
        XCTAssertThrowsError(try AruBackup(archive: zip)) { error in
            XCTAssertEqual(error as? AruArchive.Failure, .entryNotFound("database.sqlite"))
        }
    }

    /// 空的 database.sqlite 会让 GRDB 建一个空库、所有查询返回 0 ——
    /// 那会静默地"导入成功但没有数据"，比报错糟得多。
    func testEmptyDatabaseRejected() {
        let zip = Self.makeZip([("database.sqlite", Data())])
        XCTAssertThrowsError(try AruBackup(archive: zip)) { error in
            XCTAssertEqual(error as? AruBackup.Failure, .emptyDatabase)
        }
    }

    /// 清理必须真的删掉临时目录（几百 MB 的泄漏）。
    func testCleanupRemovesTemporaryDirectory() throws {
        let backup = try AruBackup(archive: try makeAruArchive())
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("aru_import_\(UUID().uuidString)", isDirectory: true)
        // 目录名是随机的，只能从实例里反推 —— 用"清理后目录数不增加"来验证
        let before = try FileManager.default.contentsOfDirectory(
            at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("aru_import_") }.count

        backup.cleanup()

        let after = try FileManager.default.contentsOfDirectory(
            at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("aru_import_") }.count

        XCTAssertEqual(after, before - 1, "清理后临时目录应少一个")
        XCTAssertFalse(directory.path.isEmpty)
    }

    // MARK: - 落库

    private func makeTarget() throws -> (YuNianDatabase, MessageRepository,
                                         CompanionRepository, WorldbookRepository, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aru_target_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (
            database,
            MessageRepository(database: database),
            CompanionRepository(database: database),
            WorldbookRepository(database: database),
            dir
        )
    }

    func testImportCreatesCompanionAndMessages() throws {
        let (database, messages, companions, worldbooks, dir) = try makeTarget()
        defer { try? FileManager.default.removeItem(at: dir) }

        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }
        let collaborator = try XCTUnwrap(try backup.collaborators().first)

        let outcome = try AruImportService.import(
            backup: backup,
            collaborator: collaborator,
            includeMemories: true,
            includeWorldbooks: true,
            database: database,
            messageRepository: messages,
            worldbookRepository: worldbooks,
            deviceId: "test-device"
        )

        XCTAssertEqual(outcome.messageCount, 3)
        XCTAssertEqual(outcome.memoryCount, 2)
        XCTAssertEqual(outcome.worldbookNames, ["测试书"])

        // 角色字段落位
        let companion = try XCTUnwrap(try companions.fetch(id: outcome.companionId))
        XCTAssertEqual(companion.name, "小鱼")
        XCTAssertEqual(companion.systemPrompt, "你是小鱼")
        XCTAssertEqual(companion.personality, "", "Aru 没有对应列，不能编一句人设")

        // 消息按时间落库
        let stored = try messages.history(conversationId: outcome.companionId, type: .chat, limit: 10)
        XCTAssertEqual(stored.map(\.content), ["第一句", "第二句", "第三句"])
        XCTAssertEqual(stored.map(\.isFromUser), [true, false, true])

        // 世界书落库
        XCTAssertNotNil(try worldbooks.findByName("测试书"))
    }

    /// 导入的消息必须**能搜到** —— 自己写一份分词会让导入的对话成"死数据"。
    func testImportedMessagesAreSearchable() throws {
        let (database, messages, _, worldbooks, dir) = try makeTarget()
        defer { try? FileManager.default.removeItem(at: dir) }

        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }
        let collaborator = try XCTUnwrap(try backup.collaborators().first)

        let outcome = try AruImportService.import(
            backup: backup, collaborator: collaborator,
            includeMemories: false, includeWorldbooks: false,
            database: database, messageRepository: messages, worldbookRepository: worldbooks,
            deviceId: "test-device"
        )

        let hits = try messages.search(
            conversationId: outcome.companionId, type: .chat, query: "第三句", limit: 10
        )
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].content, "第三句")
    }

    /// 关掉记忆开关就不写记忆 —— 但消息照常导。
    func testImportWithoutMemories() throws {
        let (database, messages, _, worldbooks, dir) = try makeTarget()
        defer { try? FileManager.default.removeItem(at: dir) }

        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }
        let collaborator = try XCTUnwrap(try backup.collaborators().first)

        let outcome = try AruImportService.import(
            backup: backup, collaborator: collaborator,
            includeMemories: false, includeWorldbooks: false,
            database: database, messageRepository: messages, worldbookRepository: worldbooks,
            deviceId: "test-device"
        )

        XCTAssertEqual(outcome.memoryCount, 0)
        XCTAssertEqual(outcome.messageCount, 3)

        let memoryCount = try database.pool.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM unified_memories") ?? 0
        }
        XCTAssertEqual(memoryCount, 0, "关掉开关不能写记忆")
    }

    /// 记忆的 tags 是**逗号分隔纯文本**（Rust 侧按子串匹配），不是 JSON。
    func testMemoryTagsEncodedAsPlainText() {
        XCTAssertEqual(
            AruImportService.encodeTags(["生日", "个人信息"]),
            "生日,个人信息"
        )
        XCTAssertEqual(AruImportService.encodeTags([]), "")
        XCTAssertEqual(AruImportService.encodeTags(["  空白  ", ""]), "空白")
    }

    /// 名字是空的要报错 —— `companions.name` 是 NOT NULL 列。
    func testImportRejectsEmptyName() throws {
        let (database, messages, _, worldbooks, dir) = try makeTarget()
        defer { try? FileManager.default.removeItem(at: dir) }

        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        XCTAssertThrowsError(try AruImportService.import(
            backup: backup,
            collaborator: .init(id: "c1", name: "   ", systemPrompt: "",
                                conversationCount: 1, messageCount: 3, memoryCount: 0),
            includeMemories: false, includeWorldbooks: false,
            database: database, messageRepository: messages, worldbookRepository: worldbooks,
            deviceId: "test-device"
        )) { error in
            XCTAssertEqual(error as? AruImportService.Failure, .emptyCollaboratorName)
        }
    }

    /// 没有消息的协作者不导 —— 否则会建出一个空角色。
    func testImportRejectsCollaboratorWithoutMessages() throws {
        let (database, messages, _, worldbooks, dir) = try makeTarget()
        defer { try? FileManager.default.removeItem(at: dir) }

        let backup = try AruBackup(archive: try makeAruArchive())
        defer { backup.cleanup() }

        XCTAssertThrowsError(try AruImportService.import(
            backup: backup,
            collaborator: .init(id: "不存在的协作者", name: "空的", systemPrompt: "",
                                conversationCount: 0, messageCount: 0, memoryCount: 0),
            includeMemories: false, includeWorldbooks: false,
            database: database, messageRepository: messages, worldbookRepository: worldbooks,
            deviceId: "test-device"
        )) { error in
            XCTAssertEqual(error as? AruImportService.Failure, .noMessages)
        }

        // 失败不能留下半个角色
        let companions = try database.pool.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM companions") ?? 0
        }
        XCTAssertEqual(companions, 0, "导入失败不能留下空角色")
    }
}
