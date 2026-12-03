import SwiftUI

/// 「我」页 —— 按真实功能分组。
///
/// ## 分组依据（来自生产 App 的实际条目）
/// - **对话**：模型渠道、用途线路、回复语言、外观与字号、通知与提醒
/// - **AI 能力**：生图设置、表情库、上下文与收据、记忆、技能、世界书
/// - **数据**：系统连接、数据与备份、用量、诊断
///
/// ## 与系统设置的区别
/// Aru 的风格是**分组卡片 + 组内细行**，不是系统 insetGrouped 列表。
/// 组标题用 11pt 大写宽字距（这是少数允许用大写标签的地方 ——
/// 它承担"分组"而不是"每个区块装饰"）。
struct LabMeView: View {
    @State private var ownerName = "你"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LabTheme.sectionGap) {
                // 身份卡
                VStack(alignment: .leading, spacing: 6) {
                    Text("我")
                        .font(LabTheme.heroFont(32))
                        .foregroundStyle(LabTheme.textPrimary)
                    Text("设置与数据都在这台设备上")
                        .font(LabTheme.meta)
                        .foregroundStyle(LabTheme.textTertiary)
                }
                .padding(.horizontal, LabTheme.pageMargin)
                .padding(.top, 8)

                identityCard

                group("对话") {
                    row("模型渠道", "对话用哪个服务商与密钥", icon: "antenna.radiowaves.left.and.right")
                    row("用途线路", "对话 / 生图 / 朗读 / 嵌入各用哪条", icon: "arrow.triangle.branch")
                    row("回复语言", "固定用哪种语言回复", icon: "character.bubble")
                    row("外观与字号", "浅色 / 深色 / 字号档位", icon: "circle.lefthalf.filled")
                    row("通知与提醒", "角标、回复提醒、每日提醒", icon: "bell")
                }

                group("AI 能力") {
                    row("生图设置", "选渠道、模型、尺寸", icon: "paintbrush.pointed")
                    row("表情库", "导入并命名，模型按标签挑", icon: "face.smiling", badge: "0 张")
                    row("上下文与收据", "看每一轮实际收到什么", icon: "list.bullet.rectangle")
                    row("记忆", "短期与长期分别看", icon: "brain", badge: "0 条")
                    row("技能", "按需加载的操作说明", icon: "wrench.and.screwdriver")
                    row("世界书", "按关键词注入设定", icon: "book.closed")
                }

                group("数据") {
                    row("系统连接", "声明了哪些系统能力", icon: "link")
                    row("数据与备份", "导出加密备份、从备份恢复", icon: "externaldrive")
                    row("用量", "token 与请求次数", icon: "chart.bar")
                    row("诊断", "构建标记、数据状态、安全基线", icon: "stethoscope")
                }

                Text("予念 1.0.0 (3)")
                    .font(LabTheme.micro)
                    .foregroundStyle(LabTheme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 24)
            }
        }
        .background(LabCanvas())
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: 身份卡

    private var identityCard: some View {
        HStack(spacing: 14) {
            LabAvatar(name: ownerName, size: 52, color: LabTheme.accent)

            VStack(alignment: .leading, spacing: 3) {
                Text(ownerName)
                    .font(LabTheme.cardTitle)
                    .foregroundStyle(LabTheme.textPrimary)
                Text("角色会用这个名字称呼你")
                    .font(LabTheme.meta)
                    .foregroundStyle(LabTheme.textTertiary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LabTheme.textTertiary)
        }
        .padding(.horizontal, LabTheme.cardPadding)
        .padding(.vertical, 16)
        .background(cardBackground)
        .padding(.horizontal, LabTheme.pageMargin)
    }

    // MARK: 分组

    @ViewBuilder
    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(LabTheme.micro)
                .tracking(0.6)
                .foregroundStyle(LabTheme.textTertiary)
                .padding(.horizontal, LabTheme.pageMargin + 4)

            VStack(spacing: 0) {
                content()
            }
            .background(cardBackground)
            .padding(.horizontal, LabTheme.pageMargin)
        }
    }

    private func row(_ title: String, _ subtitle: String,
                     icon: String, badge: String? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(LabTheme.textSecondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LabTheme.body)
                    .foregroundStyle(LabTheme.textPrimary)
                Text(subtitle)
                    .font(LabTheme.meta)
                    .foregroundStyle(LabTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let badge {
                Text(badge)
                    .font(LabTheme.meta)
                    .foregroundStyle(LabTheme.textTertiary)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LabTheme.textTertiary.opacity(0.7))
        }
        .padding(.horizontal, LabTheme.cardPadding)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: LabTheme.cardRadius, style: .continuous)
            .fill(LabTheme.card)
            .overlay(
                RoundedRectangle(cornerRadius: LabTheme.cardRadius, style: .continuous)
                    .strokeBorder(LabTheme.cardStroke, lineWidth: 1)
            )
    }
}

// MARK: - 通讯录

/// 通讯录 —— 角色列表。
struct LabContactsView: View {
    @State private var searchText = ""

    private let companions: [(name: String, persona: String, chats: Int)] = [
        ("小鱼", "温柔体贴，有点粘人的 AI 女友", 12),
        ("林晚", "安静的姐姐，擅长听你说", 8),
        ("阿澈", "理性的朋友，会给建议", 0),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LabTheme.sectionGap) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("通讯录")
                        .font(LabTheme.heroFont(32))
                        .foregroundStyle(LabTheme.textPrimary)
                    Text("\(companions.count) 位角色")
                        .font(LabTheme.meta)
                        .foregroundStyle(LabTheme.textTertiary)
                }
                .padding(.horizontal, LabTheme.pageMargin)
                .padding(.top, 8)

                VStack(spacing: 10) {
                    ForEach(companions, id: \.name) { c in
                        HStack(spacing: 14) {
                            LabAvatar(name: c.name, size: 48,
                                      color: LabTheme.characterColor(c.name))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(c.name)
                                    .font(LabTheme.cardTitle)
                                    .foregroundStyle(LabTheme.textPrimary)
                                Text(c.persona)
                                    .font(LabTheme.meta)
                                    .foregroundStyle(LabTheme.textTertiary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            if c.chats > 0 {
                                Text("\(c.chats) 段")
                                    .font(LabTheme.meta)
                                    .foregroundStyle(LabTheme.textTertiary)
                            } else {
                                Text("还没聊过")
                                    .font(LabTheme.meta)
                                    .foregroundStyle(LabTheme.textTertiary.opacity(0.7))
                            }
                        }
                        .padding(.horizontal, LabTheme.cardPadding)
                        .padding(.vertical, 15)
                        .background(
                            RoundedRectangle(cornerRadius: LabTheme.cardRadius, style: .continuous)
                                .fill(LabTheme.card)
                                .overlay(
                                    RoundedRectangle(cornerRadius: LabTheme.cardRadius, style: .continuous)
                                        .strokeBorder(LabTheme.cardStroke, lineWidth: 1)
                                )
                        )
                    }
                }
                .padding(.horizontal, LabTheme.pageMargin)

                Spacer(minLength: 24)
            }
        }
        .background(LabCanvas())
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
    }
}
