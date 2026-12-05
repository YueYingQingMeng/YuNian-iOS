import SwiftUI

/// 左侧抽屉「走廊」—— 借 Aru 的主入口结构（第 272 轮）。
///
/// # Aru 的走廊里有什么
///
/// 汉堡按钮在会话列表左上角，拉开后是一列：新建 / 群聊（带计数）/
/// 协作者列表（每人带「N 个对话」）/ 左下角设置。
///
/// # 予念为什么不是照搬一张清单
///
/// 予念已经有底栏三个 tab（予念 / 通讯录 / 我），抽屉如果再把同样的东西列一遍
/// 就是重复入口 —— 用户面对两套导航会犹豫该点哪个。
///
/// 所以这里的取舍是：**抽屉只放"跨 tab 的快捷动作"**，不复制 tab 本身：
///
/// | 抽屉项 | 去向 | 为什么放在抽屉 |
/// |---|---|---|
/// | 新建对话 | 通讯录 | 从会话列表到"选一个人"要跨 tab，抽屉是最短路径 |
/// | 角色列表 | 直接进某个会话 | 常用会话一键直达，不用先回列表再点 |
/// | 设置 | 我 | 从任何地方两步到设置 |
///
/// 换句话说：**底栏管"我在哪一类"，抽屉管"我要马上做这件事"**。
struct CorridorDrawer: View {

    /// 角色行（名字 + 会话条数）。会话列表已经算好了，直接传进来，不重复查库。
    let rows: [ConversationRepository.ConvRow]
    /// 打开某个角色的会话。
    var onOpenConversation: (Int64) -> Void
    /// 新建对话（跳通讯录选人）。
    var onNewConversation: () -> Void
    /// 打开设置（跳「我」）。
    var onOpenSettings: () -> Void
    /// 打开群聊列表（第 276 轮）。
    var onOpenGroups: () -> Void
    /// 点遮罩或选中某项后关闭。
    var onClose: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = YNTheme.palette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            header(c)

            Divider().opacity(0.5)

            actionRow(icon: "square.and.pencil",
                      title: "新建对话",
                      subtitle: "去通讯录选一位角色",
                      c: c,
                      action: onNewConversation)

            actionRow(icon: "person.3",
                      title: "群聊",
                      subtitle: "多位角色一起聊",
                      c: c,
                      action: onOpenGroups)

            Divider().opacity(0.5).padding(.leading, 20)

            characterList(c)

            Divider().opacity(0.5)

            actionRow(icon: "gearshape",
                      title: "设置",
                      subtitle: "渠道、记忆、外观与诊断",
                      c: c,
                      action: onOpenSettings)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(c.background)
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: - 头部

    private func header(_ c: YNTheme.Palette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("予念")
                .font(.footnote)
                .foregroundStyle(c.textSecondary)
            Text("走廊")
                .font(.title2.weight(.bold))
                .foregroundStyle(c.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 60)
        .padding(.bottom, 14)
    }

    // MARK: - 角色列表

    private func characterList(_ c: YNTheme.Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("角色")
                .font(.footnote)
                .foregroundStyle(c.textTertiary)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 6)

            if rows.isEmpty {
                Text("还没有对话。新建一个试试。")
                    .font(.caption)
                    .foregroundStyle(c.textTertiary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            } else {
                // 只列前 8 个：抽屉是用来"马上要做的事"的，
                // 变成一个需要滚动的长列表就失去了快捷的意义。
                ForEach(rows.prefix(8)) { row in
                    Button {
                        onOpenConversation(row.companionId)
                        onClose()
                    } label: {
                        HStack(spacing: 10) {
                            YNAvatarHalo(avatarURL: row.avatarUrl, name: row.name,
                                         size: 28, unread: false)
                            Text(row.name)
                                .font(.subheadline)
                                .foregroundStyle(c.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(row.messageCount) 段")
                                .font(.caption2)
                                .foregroundStyle(c.textTertiary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if rows.count > 8 {
                    Text("还有 \(rows.count - 8) 个 —— 去「通讯录」看全部")
                        .font(.caption2)
                        .foregroundStyle(c.textTertiary)
                        .padding(.horizontal, 20)
                        .padding(.top, 2)
                        .padding(.bottom, 8)
                } else {
                    Spacer().frame(height: 8)
                }
            }
        }
    }

    // MARK: - 动作行

    private func actionRow(icon: String,
                           title: String,
                           subtitle: String,
                           c: YNTheme.Palette,
                           action: @escaping () -> Void) -> some View {
        Button {
            action()
            onClose()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(c.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(c.textPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(c.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
