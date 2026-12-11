import XCTest

/// 群成员规则（第 278 轮）。
///
/// ## 这套测试要守住的三件事
///
/// 1. **人数下限只有一处定义** —— 建群、加成员、删成员、群聊页的发送闸门
///    都读 `GroupMembership.minimum`。分散写 `count >= 2` 的话，
///    改的时候必漏一处；漏在删成员那处的后果是"群"只剩一个人自问自答。
/// 2. **合并绝不打乱顺序** —— `companionIds` 的顺序就是发言顺序
///    （见 `GroupChatOrchestrator.speakingOrder`）。加一个人如果顺手排了个序，
///    老群每轮谁先开口会整体变一遍，用户觉得"这个群今天怪怪的"。
/// 3. **合并要去重** —— 重复 id 会让同一个人一轮里说两次；
///    在 `nameMapJSON` 里同键还会相互覆盖，看着像有人没说话。
@testable import YuNian
final class GroupMembershipTests: XCTestCase {

    // MARK: - 下限

    func testMinimumIsTwo() {
        XCTAssertEqual(GroupMembership.minimum, 2,
                       "群至少两人。这条数字被四处共用，改它等于改产品语义")
    }

    func testCanRemoveOnlyAboveMinimum() {
        XCTAssertFalse(GroupMembership.canRemove(from: []), "空群没有可删的人")
        XCTAssertFalse(GroupMembership.canRemove(from: [7]), "一个人不构成群")
        XCTAssertFalse(GroupMembership.canRemove(from: [1, 2]), "两人是下限，再删就成单聊了")
        XCTAssertTrue(GroupMembership.canRemove(from: [1, 2, 3]))
        XCTAssertTrue(GroupMembership.canRemove(from: [1, 2, 3, 4]))
    }

    // MARK: - 删

    func testRemovingKeepsRemainingOrder() {
        XCTAssertEqual(GroupMembership.removing(2, from: [3, 2, 9, 1]), [3, 9, 1],
                       "删一个不能动其他成员的相对顺序")
    }

    /// 删一个不在名单里的人 = 什么也没发生，**不报错**。
    /// 连点两次「移除」时第二次的期望结果就是"他不在里面"。
    func testRemovingAbsentIdIsNoop() {
        XCTAssertEqual(GroupMembership.removing(99, from: [1, 2, 3]), [1, 2, 3])
        XCTAssertEqual(GroupMembership.removing(1, from: []), [])
    }

    func testRemovingEveryIdLeavesEmpty() {
        // 显式标 `[Int64]`：字面量 `[4, 5]` 会被推成 `[Int]`，
        // 再赋 `removing` 的结果就报"cannot assign [Int64] to [Int]"
        // —— 这个坑真踩了，测试文件里最容易漏标注。
        var ids: [Int64] = [4, 5]
        for id: Int64 in [4, 5] {
            ids = GroupMembership.removing(id, from: ids)
        }
        XCTAssertEqual(ids, [], "规则层只管算，不拦 —— 拦是 validationFailure 的事")
    }

    // MARK: - 加

    func testMergingAppendsNewIdsInGivenOrder() {
        XCTAssertEqual(GroupMembership.merging([9, 8], into: [3, 1]),
                       [3, 1, 9, 8],
                       "老成员顺序不动，新成员按选择顺序追加")
    }

    func testMergingSkipsExistingIds() {
        XCTAssertEqual(GroupMembership.merging([1, 5, 3], into: [3, 1, 2]), [3, 1, 2, 5],
                       "已有成员跳过；5 才是新人")
    }

    /// **关键**：合并绝不能排序。
    /// 排序会让"加了一个人"变成"整个群的发言顺序重排"。
    func testMergingNeverSorts() {
        XCTAssertEqual(GroupMembership.merging([1], into: [5, 3]), [5, 3, 1])
        XCTAssertNotEqual(GroupMembership.merging([1], into: [5, 3]), [1, 3, 5])
    }

    func testMergingEmptyInputs() {
        XCTAssertEqual(GroupMembership.merging([], into: [2, 1]), [2, 1])
        XCTAssertEqual(GroupMembership.merging([4], into: []), [4])
        XCTAssertEqual(GroupMembership.merging([], into: []), [])
    }

    func testMergingIsIdempotent() {
        let once = GroupMembership.merging([7, 8], into: [1, 2])
        XCTAssertEqual(GroupMembership.merging([7, 8], into: once), once,
                       "同一批人加两次结果要一样 —— 否则重试会造出重复 id")
    }

    // MARK: - 校验

    func testValidationRejectsBelowMinimum() {
        XCTAssertNotNil(GroupMembership.validationFailure(memberIds: []))
        XCTAssertNotNil(GroupMembership.validationFailure(memberIds: [1]))
    }

    func testValidationPassesAtMinimum() {
        XCTAssertNil(GroupMembership.validationFailure(memberIds: [1, 2]))
        XCTAssertNil(GroupMembership.validationFailure(memberIds: [1, 2, 3]))
    }

    // MARK: - 名册翻译

    func testMembersSkipsIdsWithNoCompanion() {
        let members = GroupMembership.members(
            from: [2, 99, 1],
            companions: [companion(id: 2, name: "小鱼"), companion(id: 1, name: "阿岚")]
        )
        XCTAssertEqual(members.map(\.id), [2, 1],
                       "角色被删掉后残留的 id 要丢掉，否则发言顺序里多一个无名氏")
        XCTAssertEqual(members.map(\.name), ["小鱼", "阿岚"])
    }

    func testMembersCarriesAvatarForBubbles() {
        let members = GroupMembership.members(
            from: [5],
            companions: [companion(id: 5, name: "小鱼", avatarUrl: "avatar_xiaoyu")]
        )
        XCTAssertEqual(members.first?.avatarUrl, "avatar_xiaoyu",
                       "头像只给界面用，不能进 name map")
    }

    func testMembersEmptyWhenNothingMatches() {
        XCTAssertTrue(GroupMembership.members(from: [8, 9], companions: []).isEmpty)
        XCTAssertTrue(GroupMembership.members(from: [], companions: [companion(id: 1, name: "A")])
            .isEmpty)
    }

    // MARK: - 与仓储合起来走一遍

    /// 设置页删成员的完整路径：算名单 → 落库 → 读回来。
    /// 只测纯函数不测落库的话，"算对了但没存进去"这种错会漏。
    func testRemovingThenPersisting() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("group_member_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = try YuNianDatabase(
            databaseURL: dir.appendingPathComponent("yunian_database"))
        let repo = ConversationRepository(database: database)

        let id = try repo.createGroup(name: "三人行", companionIds: [11, 22, 33])
        let next = GroupMembership.removing(22, from: try repo.groupMemberIds(groupId: id))
        try repo.updateGroup(groupId: id, name: "两人行", companionIds: next)

        XCTAssertEqual(try repo.groupMemberIds(groupId: id), [11, 33],
                       "顺序也要保住：剩下的两个人谁先开口不能因为删人而换")
        XCTAssertEqual(try repo.groupRows().first?.name, "两人行")
        XCTAssertEqual(try repo.groupRows().first?.memberCount, 2)
    }

    // MARK: - 辅助

    private func companion(id: Int64,
                           name: String,
                           avatarUrl: String? = nil) -> CompanionRepository.Companion {
        CompanionRepository.Companion(
            id: id, name: name, avatarUrl: avatarUrl, age: nil,
            personality: "", backstory: nil, speakingStyle: nil, tags: nil,
            rawPrompt: nil, systemPrompt: nil, intimacy: 0, lorebookIdsJson: "[]",
            apiConfigId: nil, createdAt: 0, updatedAt: 0
        )
    }
}
