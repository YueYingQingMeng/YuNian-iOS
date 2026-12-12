import SwiftUI

/// 设置行：图标 + 标题 + **一句人话解释** + 右侧状态徽标。
///
/// ## 为什么要有副标题和徽标
/// 竞品（Aru）的设置页是同一结构：每一项都有一句
/// "这是什么"的说明，右侧徽标告诉你"现在什么状态"。
///
/// 只有标题的列表，用户必须**一项项点进去才知道是什么** ——
/// 而设置页恰恰是他最不想乱点的地方（怕改坏）。
///
/// ## 第 281 轮
/// 从 `MeView.swift` 挪到这里，并补了 `iconTint`：危险操作（解散群聊）
/// 需要一眼能看出不是普通入口，而原来图标一律用品牌色，
/// "删除"和"改名"长得一模一样。
struct YNSettingsRow: View {

    let icon: String
    let title: String
    let subtitle: String
    var badge: String?
    var badgeTint: Color?
    /// 图标与标题的语义色。`nil` = 普通入口（品牌色）。
    var iconTint: Color?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = YNTheme.palette(scheme)
        let tint = iconTint ?? c.accent
        HStack(spacing: YNTheme.Space.md) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(iconTint == nil ? c.textPrimary : tint)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(c.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: YNTheme.Space.sm)

            if let badge {
                // 设置行的徽标：系统用「次要文字色 + 无底」或「小圆角淡底」，
                // 不用胶囊（胶囊留给真正的按钮）。
                Text(badge)
                    .font(.footnote)
                    .foregroundStyle(badgeTint ?? c.textSecondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
        // 合并成一个可点元素：否则 VoiceOver 会读成三个互不相关的片段
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)。\(subtitle)\(badge.map { "，\($0)" } ?? "")")
    }
}

/// 头像行：与 `YNSettingsRow` 同一套行语言，只是左边换成**人**。
///
/// 用于群成员、角色这类"这一行是一个具体的人"的列表。
/// Aru 的协作者/成员行也是这样：头像 + 名字 + 一句状态，不是一个图标。
struct YNAvatarRow: View {

    let avatarURL: String?
    let name: String
    let subtitle: String
    var badge: String?
    /// 找不到这个人（角色已被删除）时整行降一档色，
    /// 而不是显示一个空白行。
    var isMissing = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = YNTheme.palette(scheme)
        HStack(spacing: YNTheme.Space.md) {
            CompanionAvatar(avatarURL: avatarURL,
                            // 缺失时传空名：头像里不出现"已"这种假首字。
                            name: isMissing ? "" : name,
                            size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .foregroundStyle(isMissing ? c.textTertiary : c.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(c.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: YNTheme.Space.sm)

            if let badge {
                Text(badge)
                    .font(.footnote)
                    .foregroundStyle(c.textSecondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name)。\(subtitle)\(badge.map { "，\($0)" } ?? "")")
    }
}
