import GRDB
import XCTest

/// 群聊仓储的**真实写入**（第 276 轮）。
///
/// 和 `GroupChatTests` 的区别：那边测的是一条条语句，
/// 这边专门钉「建群后立刻能被其他人读到」——因为真机上出现过
/// 「界面说建好了，库里没有」的情况，而单测当时是绿的。
@testable import YuNian
final class GroupPersistenceTests: XCTestCase {

    private func makeDatabase() throws -> (YuNianDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gpersist_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database")), dir)
    }

    /// 建群 → **换一个新的仓储实例**去读。
    ///
    /// 同一个实例读到是缓存，换实例读到才是真落库。
    func testCreateGroupIsVisibleToAnotherRepositoryInstance() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let writer = ConversationRepository(database: database)
        let id = try writer.createGroup(name: "真落库", companionIds: [1, 2])

        let reader = ConversationRepository(database: database)
        let groups = try reader.groupRows()
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.groupId, id)
        XCTAssertEqual(try reader.groupMemberIds(groupId: id), [1, 2])
    }

    /// 直接查表确认那一行真的在（不经过仓储的任何缓存层）。
    func testGroupRowExistsInTable() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let id = try ConversationRepository(database: database)
            .createGroup(name: "直接查", companionIds: [3, 4])

        let row = try database.pool.read { db in
            try Row.fetchOne(db, sql: "SELECT name, companionIds FROM chat_groups WHERE id = ?",
                             arguments: [id])
        }
        XCTAssertNotNil(row)
        XCTAssertEqual(row?["name"] as String?, "直接查")
        XCTAssertEqual(row?["companionIds"] as String?, "[3,4]")
    }

    /// 建群后群消息能落进 `.group` 类型，且**不串到 `.chat`**。
    func testGroupMessagesPersistUnderGroupType() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let repository = ConversationRepository(database: database)
        let messages = MessageRepository(database: database)
        let id = try repository.createGroup(name: "群", companionIds: [1, 2])

        try messages.insertBatch(
            [(isFromUser: true, content: "群里的第一句", timestampMs: 1_000)],
            conversationId: id, conversationType: .group
        )

        let groupHistory = try messages.history(conversationId: id, type: .group, limit: 10)
        XCTAssertEqual(groupHistory.map(\.content), ["群里的第一句"])

        let chatHistory = try messages.history(conversationId: id, type: .chat, limit: 10)
        XCTAssertTrue(chatHistory.isEmpty, "群消息不能串到单聊类型里")
    }

    /// 多个群各自独立，`groupRows` 按 `updatedAt` 倒序。
    func testMultipleGroupsAreListedNewestFirst() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        let repository = ConversationRepository(database: database)
        _ = try repository.createGroup(name: "先建的", companionIds: [1, 2])
        // 同一毫秒可能撞上，显式错开
        Thread.sleep(forTimeInterval: 0.01)
        _ = try repository.createGroup(name: "后建的", companionIds: [3, 4])

        let groups = try repository.groupRows()
        XCTAssertEqual(groups.map(\.name), ["后建的", "先建的"])
    }
}
