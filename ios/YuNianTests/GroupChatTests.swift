import GRDB
import XCTest

/// 群聊（第 276 轮）。
///
/// ## 这套测试要守住的四件事
///
/// 1. **`senderId` 是唯一能区分发言人的东西** —— 群里所有助手气泡的
///    `isFromUser` 都是 false，没有 senderId 就分不出是谁。
/// 2. **建群 / 改群 / 删群要连带的都动** —— `messages` 对 `chat_groups`
///    没有外键，不显式清会留下永远删不掉的孤儿消息。
/// 3. **成员 id 的 JSON 编解码要成对** —— 格式与 Android 的 TypeConverter 一致，
///    写错不报错，只是群成员会变空。
/// 4. **发言顺序要轮转** —— 永远同一个人开头，两次就腻。
@testable import YuNian
final class GroupChatTests: XCTestCase {

    private func makeDatabase() throws -> (YuNianDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("group_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database")), dir)
    }

    // MARK: - 编解码

    func testEncodeDecodeIdsRoundTrip() {
        XCTAssertEqual(ConversationRepository.decodeIds(ConversationRepository.encodeIds([3, 1, 2])),
                       [3, 1, 2], "顺序也要保住 —— 它决定发言顺序")
    }

    /// 坏 JSON 返回空数组而不是崩 —— 备份恢复来的数据可能不是我们写的。
    func testDecodeIdsHandlesGarbage() {
        XCTAssertEqual(ConversationRepository.decodeIds(""), [])
        XCTAssertEqual(ConversationRepository.decodeIds("不是 JSON"), [])
        XCTAssertEqual(ConversationRepository.decodeIds(#"{"a":1}"#), [])
        XCTAssertEqual(ConversationRepository.decodeIds("[1,\"x\",2]"), [1, 2],
                       "非数字元素应被跳过，而不是整段作废")
    }

    func testEncodeEmptyIds() {
        XCTAssertEqual(ConversationRepository.decodeIds(ConversationRepository.encodeIds([])), [])
    }

    // MARK: - 建群 / 读群 / 改群 / 删群

    func testCreateGroupAndReadBack() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = ConversationRepository(database: database)

        let id = try repo.createGroup(name: "测试群", companionIds: [5, 7])
        XCTAssertGreaterThan(id, 0)
        XCTAssertEqual(try repo.groupMemberIds(groupId: id), [5, 7])

        let groups = try repo.groupRows()
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].name, "测试群")
        XCTAssertEqual(groups[0].memberCount, 2)
    }

    /// 空名字回落可读名 —— `chat_groups.name` 是 NOT NULL 列。
    func testEmptyNameFallsBack() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = ConversationRepository(database: database)

        let id = try repo.createGroup(name: "   ", companionIds: [1, 2])
        XCTAssertEqual(try repo.groupRows().first?.name, "未命名群聊")
        XCTAssertEqual(try repo.groupMemberIds(groupId: id), [1, 2])
    }

    func testUpdateGroup() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = ConversationRepository(database: database)

        let id = try repo.createGroup(name: "旧名", companionIds: [1, 2])
        try repo.updateGroup(groupId: id, name: "新名", companionIds: [1, 2, 3])

        XCTAssertEqual(try repo.groupRows().first?.name, "新名")
        XCTAssertEqual(try repo.groupMemberIds(groupId: id), [1, 2, 3])
    }

    /// **关键**：删群必须连消息一起删。
    /// `messages` 对 `chat_groups` 没有外键 —— 不清的话这些消息会永远
    /// 出现在全局搜索里，用户删不掉。
    func testDeleteGroupRemovesMessagesToo() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = ConversationRepository(database: database)
        let messages = MessageRepository(database: database)

        let id = try repo.createGroup(name: "要删的群", companionIds: [1, 2])
        try messages.insertBatch(
            [(isFromUser: true, content: "群消息", timestampMs: 1_000)],
            conversationId: id, conversationType: .group
        )
        XCTAssertEqual(try messages.count(conversationId: id, conversationType: .group), 1)

        _ = try repo.deleteGroup(groupId: id, messages: messages)

        XCTAssertTrue(try repo.groupRows().isEmpty)
        XCTAssertEqual(try messages.count(conversationId: id, conversationType: .group), 0,
                       "群删了但消息还在 —— 它们会永远出现在全局搜索里")
    }

    /// 删群不能误伤别的群的消息。
    func testDeleteGroupDoesNotTouchOtherGroups() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = ConversationRepository(database: database)
        let messages = MessageRepository(database: database)

        let keep = try repo.createGroup(name: "保留", companionIds: [1, 2])
        let drop = try repo.createGroup(name: "删掉", companionIds: [3, 4])
        try messages.insertBatch([(isFromUser: true, content: "保留的", timestampMs: 1_000)],
                                 conversationId: keep, conversationType: .group)
        try messages.insertBatch([(isFromUser: true, content: "删掉的", timestampMs: 1_000)],
                                 conversationId: drop, conversationType: .group)

        _ = try repo.deleteGroup(groupId: drop, messages: messages)

        XCTAssertEqual(try messages.count(conversationId: keep, conversationType: .group), 1)
        XCTAssertEqual(try messages.count(conversationId: drop, conversationType: .group), 0)
    }

    /// 群消息与单聊消息**不能串**：同一个 conversationId、不同类型，
    /// 各查各的。串了的话群消息会出现在某个角色的私聊里。
    func testGroupAndChatMessagesAreIsolated() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let messages = MessageRepository(database: database)
        try messages.insertBatch([(isFromUser: true, content: "群里的", timestampMs: 1_000)],
                                 conversationId: 9, conversationType: .group)
        try messages.insertBatch([(isFromUser: true, content: "私聊的", timestampMs: 2_000)],
                                 conversationId: 9, conversationType: .chat)

        let groupHistory = try messages.history(conversationId: 9, type: .group, limit: 10)
        let chatHistory = try messages.history(conversationId: 9, type: .chat, limit: 10)
        XCTAssertEqual(groupHistory.map(\.content), ["群里的"])
        XCTAssertEqual(chatHistory.map(\.content), ["私聊的"])
    }

    /// `senderId` 必须能被读回来 —— 这是群里区分发言人的**唯一**依据。
    func testSenderIdIsReadBack() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let messages = MessageRepository(database: database)

        _ = try messages.insert(
            conversationId: 9, conversationType: .group, isFromUser: false,
            senderId: 42, type: "TEXT", content: "我是 42 号成员", searchContent: "",
            timestamp: 1_000
        )

        let history = try messages.history(conversationId: 9, type: .group, limit: 10)
        XCTAssertEqual(history.first?.senderId, 42,
                       "senderId 读不回来，群聊就分不出是谁说的")
    }

    // MARK: - 轮转顺序

    /// 名字映射的键必须是**字符串** —— Rust 侧 `as_object()` 只接受字符串键，
    /// 传数字键会被 serde 拒绝，然后 name map 静默失效。
    func testNameMapUsesStringKeys() throws {
        let members = [
            GroupChatOrchestrator.Member(id: 1, name: "小鱼"),
            GroupChatOrchestrator.Member(id: 2, name: "阿岚"),
        ]
        let json = GroupChatOrchestrator.nameMapJSON(members)
        let data = try XCTUnwrap(json.data(using: .utf8))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])

        XCTAssertEqual(parsed["1"], "小鱼")
        XCTAssertEqual(parsed["2"], "阿岚")
        XCTAssertEqual(parsed.count, 2)
    }

    func testNameMapEmpty() {
        XCTAssertEqual(GroupChatOrchestrator.nameMapJSON([]), "{}")
    }

    /// 发言顺序轮转：每轮换一个人开头，但**顺序本身可预测**（不是随机）。
    func testSpeakingOrderRotates() {
        let members = [
            GroupChatOrchestrator.Member(id: 1, name: "A"),
            GroupChatOrchestrator.Member(id: 2, name: "B"),
            GroupChatOrchestrator.Member(id: 3, name: "C"),
        ]
        XCTAssertEqual(GroupChatOrchestrator.speakingOrder(members, turnIndex: 0).map(\.id), [1, 2, 3])
        XCTAssertEqual(GroupChatOrchestrator.speakingOrder(members, turnIndex: 1).map(\.id), [2, 3, 1])
        XCTAssertEqual(GroupChatOrchestrator.speakingOrder(members, turnIndex: 2).map(\.id), [3, 1, 2])
        // 回到起点 —— 周期必须是人数
        XCTAssertEqual(GroupChatOrchestrator.speakingOrder(members, turnIndex: 3).map(\.id), [1, 2, 3])
    }

    /// 每个人都能轮到开头，且**成员集合不变**（不能因为轮转丢了人）。
    func testRotationCoversEveryoneAsFirstSpeaker() {
        let members = (1...4).map { GroupChatOrchestrator.Member(id: Int64($0), name: "M\($0)") }
        var firstSpeakers: Set<Int64> = []
        for turn in 0..<members.count {
            let order = GroupChatOrchestrator.speakingOrder(members, turnIndex: turn)
            firstSpeakers.insert(order[0].id)
            XCTAssertEqual(Set(order.map(\.id)), Set(members.map(\.id)), "轮转不能丢人")
        }
        XCTAssertEqual(firstSpeakers.count, members.count, "每个人都该轮到开头")
    }

    func testSpeakingOrderSingleMember() {
        let members = [GroupChatOrchestrator.Member(id: 1, name: "独苗")]
        XCTAssertEqual(GroupChatOrchestrator.speakingOrder(members, turnIndex: 5).map(\.id), [1])
    }
}
