import GRDB
import XCTest

/// 全局消息搜索（第 262 轮）。
///
/// ## 这套测试守的是什么
/// 会话列表搜索只匹配角色名与最后一条消息；聊天内搜索只在当前会话。
/// 全局搜索走 FTS 表 —— 而 FTS 索引由写入方**手工维护**（没有外键），
/// 漏了索引就搜不到，且**不报错**。所以这里要确认：
/// 1. 写入消息时索引确实被建
/// 2. 跨会话都能搜到
/// 3. 搜不到时返回空而不是崩
@testable import YuNian
final class GlobalSearchTests: XCTestCase {

    private func makeEnv() throws -> (YuNianDatabase, MessageRepository, CompanionRepository, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gsearch_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (database, MessageRepository(database: database),
                CompanionRepository(database: database), dir)
    }

    @discardableResult
    private func insert(_ messages: MessageRepository, companion: Int64, text: String) throws -> Int64 {
        try messages.insert(conversationId: companion, conversationType: .chat,
                            isFromUser: false, senderId: companion,
                            type: "TEXT", content: text, searchContent: text)
    }

    /// 跨会话都能搜到 —— 这是全局搜索与聊天内搜索的根本区别。
    func testSearchesAcrossConversations() throws {
        let (database, messages, companions, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = try companions.create(name: "甲", personality: "x")
        let b = try companions.create(name: "乙", personality: "x")
        try insert(messages, companion: a, text: "我们去看海吧")
        try insert(messages, companion: b, text: "海边风很大")

        let ids = try database.searchMessageIds(matching: "海", limit: 50)
        XCTAssertEqual(ids.count, 2, "两个会话里的「海」都该搜到")
    }

    /// 搜不到 → 空数组，不崩。
    func testNoMatchReturnsEmpty() throws {
        let (database, messages, companions, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = try companions.create(name: "甲", personality: "x")
        try insert(messages, companion: a, text: "今天天气不错")

        XCTAssertTrue(try database.searchMessageIds(matching: "量子力学").isEmpty)
    }

    /// 空查询 → 空结果（不能把全库都吐出来）。
    func testEmptyQueryReturnsEmpty() throws {
        let (database, messages, companions, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = try companions.create(name: "甲", personality: "x")
        try insert(messages, companion: a, text: "你好")

        XCTAssertTrue(try database.searchMessageIds(matching: "").isEmpty)
        XCTAssertTrue(try database.searchMessageIds(matching: "   ").isEmpty)
    }

    /// limit 生效 —— 避免一次拉几千条卡住界面。
    func testRespectsLimit() throws {
        let (database, messages, companions, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = try companions.create(name: "甲", personality: "x")
        for i in 0..<20 {
            try insert(messages, companion: a, text: "测试消息 \(i)")
        }

        let ids = try database.searchMessageIds(matching: "测试", limit: 5)
        XCTAssertLessThanOrEqual(ids.count, 5)
    }
}
