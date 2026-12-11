import Foundation

/// 群成员规则（第 278 轮）。
///
/// # 为什么规则要单独成一层
///
/// 「群至少 2 人」这条规则在建群、加成员、删成员三处都要判定。
/// 三处各写一遍 `count >= 2` 的话，改的时候一定漏一处 ——
/// 漏在删成员那处的后果是：界面允许你删到只剩 1 人，
/// 于是这个"群"再说话时只有一个角色自问自答，用户以为群坏了。
///
/// 所以判定抽成纯函数：不碰 UI、不碰数据库，能单独测。
/// `ConversationRepository.createGroup` / `GroupSettingsView` /
/// `GroupChatTests` 都调到同一份。
///
/// # 为什么顺序要保住
///
/// `companionIds` 的顺序就是发言顺序（见 `GroupChatOrchestrator.speakingOrder`）。
/// 所以合并成员时**绝不能排序**：加一个人就等于给老群重新洗一遍发言顺序。
enum GroupMembership {

    /// 群的人数下限。建群与删成员共用一个常量。
    ///
    /// 1 人还能"群聊"吗？技术上能（引擎照常跑一轮），但语义上不是群 ——
    /// 而且单聊已经有更好的入口。低于这个数就引导用户去解散、去单聊。
    static let minimum = 2

    /// 还能不能再删一个人。
    static func canRemove(from memberIds: [Int64]) -> Bool {
        memberIds.count > minimum
    }

    /// 去掉一个成员。不在列表里就原样返回 —— 不报错。
    ///
    /// 不报错是刻意的：连点两次「移除」、或两个人同时移除同一个 id 时，
    /// 第二次的期望结果就是"他不在里面"，弹个错误反而莫名其妙。
    static func removing(_ id: Int64, from memberIds: [Int64]) -> [Int64] {
        memberIds.filter { $0 != id }
    }

    /// 把新成员并进现有名单。
    ///
    /// 顺序：**原有顺序不动，新增按传入顺序追加**。
    /// 已在名单里的 id 跳过 —— 重复 id 会让同一个人在一轮里说两次，
    /// 而且 `nameMapJSON` 里同键会被后者覆盖，看着像有人没说话。
    static func merging(_ incoming: [Int64], into existing: [Int64]) -> [Int64] {
        var result = existing
        for id in incoming where !result.contains(id) {
            result.append(id)
        }
        return result
    }

    /// 保存前的校验。返回 `nil` 表示可以存。
    ///
    /// 群名留空**不拦** —— 与建群一致：仓储会给「未命名群聊」兜底，
    /// 界面不该比数据层更严，否则用户清空名字想重打一遍就被挡住了。
    static func validationFailure(memberIds: [Int64]) -> String? {
        if memberIds.count < minimum {
            return "群聊至少要 \(minimum) 位成员。只想留一个人，就解散群改成单聊。"
        }
        return nil
    }

    /// 成员名册：把 id 列表翻成角色。
    ///
    /// 找不到的 id **丢掉**而不是填占位 —— 角色被删掉后群里的残留 id
    /// 会让发言顺序里多出一个"无名氏"，它一发言就是一气泡空白。
    /// 名册变短之后 `speakingOrder` 自然少一个人，不用额外处理。
    static func members(from ids: [Int64],
                        companions: [CompanionRepository.Companion])
        -> [GroupChatOrchestrator.Member] {
        ids.compactMap { id in
            companions.first { $0.id == id }.map {
                GroupChatOrchestrator.Member(id: $0.id,
                                             name: $0.name,
                                             avatarUrl: $0.avatarUrl)
            }
        }
    }
}
