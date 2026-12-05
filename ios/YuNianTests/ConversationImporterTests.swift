import XCTest

/// 聊天记录迁移的解析层（第 265 轮）。
///
/// ## 这一套测试要回答的问题
///
/// 1. **三种格式都能认出来**，且不会互相误判（JSON 不会被当成 Markdown）；
/// 2. ChatGPT 的**树**要按 `current_node` 回溯，不能把用户重生成后丢弃的分叉也导进来；
/// 3. `system` / `tool` 消息**不是用户内容**，必须跳过而不是塞进对话；
/// 4. 时间戳**单调递增**（同一毫秒会让消息排序不稳定）；
/// 5. 认不出格式时**给具体原因**，不能静默返回空数组骗调用方。
@testable import YuNian
final class ConversationImporterTests: XCTestCase {

    // MARK: - ChatGPT

    /// 最小可用的 ChatGPT 导出：两个节点，user → assistant。
    private static func chatGPT(_ conversations: String) -> Data {
        Data("""
        [{
          "id": "conv-1",
          "title": "蓝色测试",
          "create_time": 1700000000.0,
          "current_node": "n2",
          "mapping": {
            "root": { "id": "root", "parent": null, "children": ["n1"] },
            "n1": {
              "id": "n1", "parent": "root", "children": ["n2"],
              "message": {
                "author": { "role": "user" },
                "content": { "content_type": "text", "parts": ["记住：我喜欢蓝色"] },
                "create_time": 1700000001.0
              }
            },
            "n2": {
              "id": "n2", "parent": "n1", "children": [],
              "message": {
                "author": { "role": "assistant" },
                "content": { "content_type": "text", "parts": ["记住了。"] },
                "create_time": 1700000002.0
              }
            }
          }
        }]
        """.utf8)
    }

    func testChatGPTBasic() throws {
        let (source, outcome) = ConversationImporter.import(bytes: Self.chatGPT(""))
        XCTAssertEqual(source, .chatGPT)

        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出一个会话，实际 \(outcome)")
        }
        XCTAssertEqual(conversation.title, "蓝色测试")
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertTrue(conversation.messages[0].isFromUser)
        XCTAssertEqual(conversation.messages[0].text, "记住：我喜欢蓝色")
        XCTAssertFalse(conversation.messages[1].isFromUser)
        XCTAssertEqual(conversation.userMessageCount, 1)
        XCTAssertEqual(conversation.assistantMessageCount, 1)
    }

    /// 秒要转成毫秒。`1700000001.0` 秒 → `1700000001000` 毫秒。
    func testChatGPTTimestampConvertedToMilliseconds() throws {
        let (_, outcome) = ConversationImporter.import(bytes: Self.chatGPT(""))
        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话")
        }
        XCTAssertEqual(conversation.messages[0].timestampMs, 1_700_000_001_000)
        XCTAssertEqual(conversation.createdAtMs, 1_700_000_000_000)
    }

    /// **关键用例**：`current_node` 只指向 `n1b`，`n1a` 是用户重生成后丢弃的分叉。
    /// 从 `mapping` 全量遍历会把它也导进来 —— 那是错的。
    func testChatGPTFollowsCurrentNodeNotAllBranches() throws {
        let json = Data("""
        [{
          "id": "c", "title": "分叉", "create_time": 1700000000.0,
          "current_node": "n1b",
          "mapping": {
            "n0": {
              "id": "n0", "parent": null, "children": ["n1a", "n1b"],
              "message": {
                "author": { "role": "user" },
                "content": { "content_type": "text", "parts": ["原始问题"] },
                "create_time": 1700000001.0
              }
            },
            "n1a": {
              "id": "n1a", "parent": "n0", "children": [],
              "message": {
                "author": { "role": "assistant" },
                "content": { "content_type": "text", "parts": ["被丢弃的回答"] },
                "create_time": 1700000002.0
              }
            },
            "n1b": {
              "id": "n1b", "parent": "n0", "children": [],
              "message": {
                "author": { "role": "assistant" },
                "content": { "content_type": "text", "parts": ["保留下来的回答"] },
                "create_time": 1700000003.0
              }
            }
          }
        }]
        """.utf8)

        let (_, outcome) = ConversationImporter.import(bytes: json)
        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话")
        }
        let texts = conversation.messages.map(\.text)
        XCTAssertEqual(texts, ["原始问题", "保留下来的回答"], "只应走 current_node 那条分支")
        XCTAssertFalse(texts.contains("被丢弃的回答"))
    }

    /// `system`（自定义指令）和 `tool`（工具回执）不是对话内容。
    func testChatGPTSkipsSystemAndToolRoles() throws {
        let json = Data("""
        [{
          "id": "c", "title": "t", "create_time": 1700000000.0,
          "current_node": "n3",
          "mapping": {
            "n0": {
              "id": "n0", "parent": null, "children": ["n1"],
              "message": {
                "author": { "role": "system" },
                "content": { "content_type": "text", "parts": ["你是助手"] },
                "create_time": 1700000000.5
              }
            },
            "n1": {
              "id": "n1", "parent": "n0", "children": ["n2"],
              "message": {
                "author": { "role": "user" },
                "content": { "content_type": "text", "parts": ["你好"] },
                "create_time": 1700000001.0
              }
            },
            "n2": {
              "id": "n2", "parent": "n1", "children": ["n3"],
              "message": {
                "author": { "role": "tool" },
                "content": { "content_type": "text", "parts": ["工具输出"] },
                "create_time": 1700000002.0
              }
            },
            "n3": {
              "id": "n3", "parent": "n2", "children": [],
              "message": {
                "author": { "role": "assistant" },
                "content": { "content_type": "text", "parts": ["你好呀"] },
                "create_time": 1700000003.0
              }
            }
          }
        }]
        """.utf8)

        let (_, outcome) = ConversationImporter.import(bytes: json)
        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话")
        }
        XCTAssertEqual(conversation.messages.map(\.text), ["你好", "你好呀"])
    }

    /// 多模态消息里的图片是对象，不能变成空字符串把整条消息吞掉。
    func testChatGPTMultimodalKeepsTextAndMarksImage() throws {
        let json = Data("""
        [{
          "id": "c", "title": "t", "create_time": 1700000000.0,
          "current_node": "n1",
          "mapping": {
            "n0": {
              "id": "n0", "parent": null, "children": ["n1"],
              "message": {
                "author": { "role": "user" },
                "content": {
                  "content_type": "multimodal_text",
                  "parts": ["这是什么", { "content_type": "image_asset_pointer" }]
                },
                "create_time": 1700000001.0
              }
            }
          }
        }]
        """.utf8)

        let (_, outcome) = ConversationImporter.import(bytes: json)
        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话")
        }
        XCTAssertEqual(conversation.messages[0].text, "这是什么\n[image_asset_pointer]")
    }

    // MARK: - Claude

    func testClaudeBasic() throws {
        let json = Data("""
        [{
          "uuid": "u1",
          "name": "生日",
          "created_at": "2024-03-15T10:00:00.000000Z",
          "chat_messages": [
            {
              "uuid": "m1", "sender": "human",
              "text": "我生日是 3 月 15 日",
              "created_at": "2024-03-15T10:00:01.000000Z"
            },
            {
              "uuid": "m2", "sender": "assistant",
              "text": "记住了。",
              "created_at": "2024-03-15T10:00:02.000000Z"
            }
          ]
        }]
        """.utf8)

        let (source, outcome) = ConversationImporter.import(bytes: json)
        XCTAssertEqual(source, .claude)

        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话，实际 \(outcome)")
        }
        XCTAssertEqual(conversation.title, "生日")
        XCTAssertEqual(conversation.messages.map(\.text), ["我生日是 3 月 15 日", "记住了。"])
        XCTAssertTrue(conversation.messages[0].isFromUser)
        XCTAssertFalse(conversation.messages[1].isFromUser)
    }

    /// Claude 导出里 `text` 与 `content[0].text` 是同一份内容 —— 不能拼两遍。
    func testClaudeDoesNotDuplicateTextAndContent() throws {
        let json = Data("""
        [{
          "uuid": "u1", "name": "t",
          "created_at": "2024-03-15T10:00:00.000000Z",
          "chat_messages": [{
            "uuid": "m1", "sender": "human",
            "text": "只应出现一次",
            "content": [{ "type": "text", "text": "只应出现一次" }],
            "created_at": "2024-03-15T10:00:01.000000Z"
          }]
        }]
        """.utf8)

        let (_, outcome) = ConversationImporter.import(bytes: json)
        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话")
        }
        XCTAssertEqual(conversation.messages[0].text, "只应出现一次")
    }

    /// 只有 `content` 没有 `text` 的老导出也要能读。
    func testClaudeFallsBackToContentBlocks() throws {
        let json = Data("""
        [{
          "uuid": "u1", "name": "t",
          "created_at": "2024-03-15T10:00:00.000000Z",
          "chat_messages": [{
            "uuid": "m1", "sender": "human",
            "content": [{ "type": "text", "text": "来自 content" }],
            "created_at": "2024-03-15T10:00:01.000000Z"
          }]
        }]
        """.utf8)

        let (_, outcome) = ConversationImporter.import(bytes: json)
        guard case let .success(conversations) = outcome, let conversation = conversations.first else {
            return XCTFail("应解析出会话")
        }
        XCTAssertEqual(conversation.messages[0].text, "来自 content")
    }

    // MARK: - Markdown

    func testMarkdownEnglishMarkers() throws {
        let conversations = ConversationImporter.parseMarkdown("""
        **User:** 你好
        **Assistant:** 你好呀

        **User:** 今天天气不错
        **Assistant:** 是呀
        """)

        XCTAssertEqual(conversations.count, 1)
        let conversation = try XCTUnwrap(conversations.first)
        XCTAssertEqual(conversation.messages.map(\.text), ["你好", "你好呀", "今天天气不错", "是呀"])
        XCTAssertTrue(conversation.messages[0].isFromUser)
    }

    func testMarkdownChineseMarkers() throws {
        let conversations = ConversationImporter.parseMarkdown("""
        用户：记住我喜欢蓝色
        助手：记住了
        """)

        let conversation = try XCTUnwrap(conversations.first)
        XCTAssertEqual(conversation.messages.map(\.text), ["记住我喜欢蓝色", "记住了"])
        XCTAssertTrue(conversation.messages[0].isFromUser)
    }

    /// 同一人的连续段落要合并 —— 导出工具常插空行，不合并会把一句话拆成好几条。
    func testMarkdownMergesConsecutiveSameSpeaker() throws {
        let conversations = ConversationImporter.parseMarkdown("""
        User: 第一段

        还是同一段
        Assistant: 收到
        """)

        let conversation = try XCTUnwrap(conversations.first)
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertEqual(conversation.messages[0].text, "第一段\n\n还是同一段")
    }

    /// 时间戳必须单调递增。全 0 会让消息排序不稳定（同毫秒靠 id，但 id 也是插入序）。
    func testMarkdownTimestampsAreStrictlyIncreasing() throws {
        let conversations = ConversationImporter.parseMarkdown("""
        User: a
        Assistant: b
        User: c
        """)
        let conversation = try XCTUnwrap(conversations.first)
        XCTAssertEqual(conversation.messages.map(\.timestampMs), [0, 1000, 2000])
    }

    /// 没有说话人标记的普通文本不该被当成对话。
    func testMarkdownWithoutMarkersReturnsEmpty() {
        let conversations = ConversationImporter.parseMarkdown("就是一段普通的话，没有任何说话人标记。")
        XCTAssertTrue(conversations.isEmpty)
    }

    // MARK: - 失败路径

    func testEmptyInputReportsReason() {
        let (source, outcome) = ConversationImporter.import(bytes: Data())
        XCTAssertNil(source)
        guard case let .unrecognized(hint) = outcome else {
            return XCTFail("空文件应返回 unrecognized")
        }
        XCTAssertFalse(hint.isEmpty, "必须给具体原因，不能是空字符串")
    }

    /// 是 JSON 数组但不是任何已知导出 —— 要说清"缺什么"，不能只说"格式错误"。
    func testUnknownJSONArrayReportsWhatIsMissing() {
        let (source, outcome) = ConversationImporter.import(bytes: Data("[{\"foo\": 1}]".utf8))
        XCTAssertNil(source)
        guard case let .unrecognized(hint) = outcome else {
            return XCTFail("应返回 unrecognized")
        }
        XCTAssertTrue(hint.contains("mapping"), "应指出缺 mapping，实际：\(hint)")
        XCTAssertTrue(hint.contains("chat_messages"), "应指出缺 chat_messages，实际：\(hint)")
    }

    /// 带 UTF-8 BOM 的导出很常见 —— `JSONSerialization` 会因为 BOM 直接报错。
    func testStripsUTF8BOM() {
        var bytes = Data([0xEF, 0xBB, 0xBF])
        bytes.append(Self.chatGPT(""))

        let (source, outcome) = ConversationImporter.import(bytes: bytes)
        XCTAssertEqual(source, .chatGPT)
        guard case .success = outcome else {
            return XCTFail("带 BOM 也应能解析")
        }
    }

    /// 非 UTF-8（例如误选了一张图片）要给明确提示，不能崩。
    func testBinaryInputReportsReason() {
        let bytes = Data([0xFF, 0xFE, 0xFD, 0x00, 0x01])
        let (source, outcome) = ConversationImporter.import(bytes: bytes)
        XCTAssertNil(source)
        guard case .unrecognized = outcome else {
            return XCTFail("二进制应返回 unrecognized")
        }
    }

    // MARK: - 格式判定

    /// 一个空数组既不是 ChatGPT 也不是 Claude —— 不能瞎认。
    func testEmptyJSONArrayIsNotClaimedAsAnyFormat() {
        let (source, outcome) = ConversationImporter.import(bytes: Data("[]".utf8))
        XCTAssertNil(source)
        guard case .unrecognized = outcome else {
            return XCTFail("空数组应返回 unrecognized")
        }
    }

    // MARK: - 合并（多会话 → 一条对话）

    /// 多选时按时间升序合并 —— 否则用户会看到「2024 年 3 月」排在「2023 年 12 月」后面。
    func testMergedMessagesSortedByTimestamp() {
        let older = ConversationImporter.ImportedConversation(
            id: "older", title: "早", createdAtMs: 1_000,
            messages: [.init(isFromUser: true, text: "早的问题", timestampMs: 2_000)]
        )
        let newer = ConversationImporter.ImportedConversation(
            id: "newer", title: "晚", createdAtMs: 1_000,
            messages: [.init(isFromUser: false, text: "晚的回答", timestampMs: 1_000)]
        )

        // 故意把"晚"的放前面，结果必须仍是按时间排
        let merged = ConversationImporter.mergedMessages([newer, older])
        XCTAssertEqual(merged.map(\.text), ["晚的回答", "早的问题"])
    }

    /// 时间完全相同时按**入参顺序**（稳定）——
    /// 否则每次进来顺序都可能变，用户会觉得"每次导入结果不一样"。
    func testMergedMessagesStableForEqualTimestamps() {
        let first = ConversationImporter.ImportedConversation(
            id: "a", title: "A", createdAtMs: 0,
            messages: [
                .init(isFromUser: true, text: "A1", timestampMs: 1_000),
                .init(isFromUser: false, text: "A2", timestampMs: 1_000),
            ]
        )
        let second = ConversationImporter.ImportedConversation(
            id: "b", title: "B", createdAtMs: 0,
            messages: [.init(isFromUser: true, text: "B1", timestampMs: 1_000)]
        )

        XCTAssertEqual(
            ConversationImporter.mergedMessages([first, second]).map(\.text),
            ["A1", "A2", "B1"]
        )
    }

    func testMergedMessagesEmpty() {
        XCTAssertTrue(ConversationImporter.mergedMessages([]).isEmpty)
    }

    // MARK: - 落库

    private func makeDatabase() throws -> (YuNianDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("import_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (database, dir)
    }

    /// 整批写入：元数据 + 正文 + FTS 三张表都要有，且 id 顺序与入参一致。
    func testInsertBatchWritesAllThreeTables() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = MessageRepository(database: database)

        let ids = try repo.insertBatch([
            (isFromUser: true, content: "我最喜欢蓝色", timestampMs: 1_000),
            (isFromUser: false, content: "记住了", timestampMs: 2_000),
        ], conversationId: 7, conversationType: .chat)

        XCTAssertEqual(ids.count, 2)
        XCTAssertLessThan(ids[0], ids[1], "id 必须按入参顺序递增")

        let stored = try repo.history(conversationId: 7, type: .chat, limit: 10)
        XCTAssertEqual(stored.map(\.content), ["我最喜欢蓝色", "记住了"])
        XCTAssertTrue(stored[0].isFromUser)
        XCTAssertFalse(stored[1].isFromUser)
        XCTAssertEqual(stored.map(\.timestamp), [1_000, 2_000])

        // FTS 必须真的建了索引 —— 否则"导进来了但搜不到"
        let hits = try repo.search(conversationId: 7, type: .chat, query: "蓝色", limit: 10)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].content, "我最喜欢蓝色")
    }

    /// 空批次不该写任何东西，也不该报错。
    func testInsertBatchEmptyIsNoOp() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = MessageRepository(database: database)

        let ids = try repo.insertBatch([], conversationId: 7, conversationType: .chat)
        XCTAssertTrue(ids.isEmpty)
        XCTAssertEqual(try repo.count(conversationId: 7, conversationType: .chat), 0)
    }

    /// 计数口径与列表页「共 N 条」一致：**排除 REASONING / TOOL_ACTIVITY**。
    /// 不一致会让用户看到「导入了 2 条，怎么变成 4 条了」。
    func testCountExcludesReasoningAndToolActivity() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = MessageRepository(database: database)

        try repo.insertBatch([
            (isFromUser: true, content: "你好", timestampMs: 1_000),
            (isFromUser: false, content: "你好呀", timestampMs: 2_000),
        ], conversationId: 7, conversationType: .chat)

        // 过程记录不是消息
        _ = try repo.insert(
            conversationId: 7, conversationType: .chat, isFromUser: false, senderId: 0,
            type: "REASONING", content: "思考中", searchContent: "", timestamp: 1_500
        )
        _ = try repo.insert(
            conversationId: 7, conversationType: .chat, isFromUser: false, senderId: 0,
            type: "TOOL_ACTIVITY", content: "调工具", searchContent: "", timestamp: 1_600
        )

        XCTAssertEqual(try repo.count(conversationId: 7, conversationType: .chat), 2)
    }

    /// 计数只看目标会话 —— 别的角色的记录不能算进来。
    func testCountScopedToConversation() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = MessageRepository(database: database)

        try repo.insertBatch(
            [(isFromUser: true, content: "A", timestampMs: 1_000)],
            conversationId: 1, conversationType: .chat
        )
        try repo.insertBatch(
            [(isFromUser: true, content: "B", timestampMs: 1_000),
             (isFromUser: false, content: "B2", timestampMs: 2_000)],
            conversationId: 2, conversationType: .chat
        )

        XCTAssertEqual(try repo.count(conversationId: 1, conversationType: .chat), 1)
        XCTAssertEqual(try repo.count(conversationId: 2, conversationType: .chat), 2)
    }
}
