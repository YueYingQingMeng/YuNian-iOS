import SwiftUI

/// 「我」页 —— 按 Prompt：设置页用 `insetGrouped`，每组一张卡片。
/// 组标题 11pt 大写宽字距（承担"分组"，不是装饰）。
struct LabMeView: View {
    @Environment(\.colorScheme) private var scheme

    private var textPrimary: Color { scheme == .dark ? LabTheme.darkTextPrimary : LabTheme.lightTextPrimary }
    private var textSecondary: Color { scheme == .dark ? LabTheme.darkTextSecondary : LabTheme.lightTextSecondary }
    private var textTertiary: Color { scheme == .dark ? LabTheme.darkTextTertiary : LabTheme.lightTextTertiary }
    private var surface: Color { scheme == .dark ? LabTheme.darkSurface : LabTheme.lightSurface }
    private var accent: Color { scheme == .dark ? LabTheme.darkAccent : LabTheme.lightAccent }

    private struct Item: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let icon: String
        var badge: String? = nil
    }

    private let dialogue: [Item] = [
        .init(title: "模型渠道", subtitle: "对话用哪个服务商与密钥", icon: "antenna.radiowaves.left.and.right"),
        .init(title: "用途线路", subtitle: "对话 / 生图 / 朗读 / 嵌入各用哪条", icon: "arrow.triangle.branch"),
        .init(title: "回复语言", subtitle: "固定用哪种语言回复", icon: "character.bubble"),
        .init(title: "外观与字号", subtitle: "浅色 / 深色 / 字号档位", icon: "circle.lefthalf.filled"),
        .init(title: "通知与提醒", subtitle: "角标、回复提醒、每日提醒", icon: "bell"),
    ]

    private let abilities: [Item] = [
        .init(title: "生图设置", subtitle: "选渠道、模型、尺寸", icon: "paintbrush.pointed"),
        .init(title: "表情库", subtitle: "导入并命名，模型按标签挑", icon: "face.smiling", badge: "0 张"),
        .init(title: "上下文与收据", subtitle: "看每一轮实际收到什么", icon: "list.bullet.rectangle"),
        .init(title: "记忆", subtitle: "短期与长期分别看", icon: "brain", badge: "0 条"),
        .init(title: "技能", subtitle: "按需加载的操作说明", icon: "wrench.and.screwdriver"),
        .init(title: "世界书", subtitle: "按关键词注入设定", icon: "book.closed"),
    ]

    private let data: [Item] = [
        .init(title: "系统连接", subtitle: "声明了哪些系统能力", icon: "link"),
        .init(title: "数据与备份", subtitle: "导出加密备份、从备份恢复", icon: "externaldrive"),
        .init(title: "用量", subtitle: "token 与请求次数", icon: "chart.bar"),
        .init(title: "诊断", subtitle: "构建标记、数据状态、安全基线", icon: "stethoscope"),
    ]

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    LabAvatar(name: "你", size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("你")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(textPrimary)
                        Text("角色会用这个名字称呼你")
                            .font(.system(size: 12))
                            .foregroundStyle(textTertiary)
                    }
                }
                .padding(.vertical, 4)
            }

            section("对话", items: dialogue)
            section("AI 能力", items: abilities)
            section("数据", items: data)

            Section {
                Text("予念 1.0.0 (3)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(textTertiary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(LabBackground())
        .navigationTitle("我")
        .navigationBarTitleDisplayMode(.large)
    }

    private func section(_ title: String, items: [Item]) -> some View {
        Section {
            ForEach(items) { item in
                HStack(spacing: 14) {
                    Image(systemName: item.icon)
                        .font(.system(size: 15))
                        .foregroundStyle(textSecondary)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 17))
                            .foregroundStyle(textPrimary)
                        Text(item.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(textTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if let badge = item.badge {
                        Text(badge)
                            .font(.system(size: 12))
                            .foregroundStyle(textTertiary)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(textTertiary.opacity(0.7))
                }
                .padding(.vertical, 2)
                .listRowBackground(surface)
            }
        } header: {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .medium))
                .tracking(0.6)
                .foregroundStyle(textTertiary)
        }
    }
}

// MARK: - 通讯录

struct LabContactsView: View {
    @Environment(\.colorScheme) private var scheme

    private var textPrimary: Color { scheme == .dark ? LabTheme.darkTextPrimary : LabTheme.lightTextPrimary }
    private var textTertiary: Color { scheme == .dark ? LabTheme.darkTextTertiary : LabTheme.lightTextTertiary }
    private var surface: Color { scheme == .dark ? LabTheme.darkSurface : LabTheme.lightSurface }

    private let companions: [(name: String, persona: String, chats: Int)] = [
        ("小鱼", "温柔体贴，有点粘人的 AI 女友", 12),
        ("林晚", "安静的姐姐，擅长听你说", 8),
        ("阿澈", "理性的朋友，会给建议", 0),
    ]

    var body: some View {
        List {
            Section {
                ForEach(companions, id: \.name) { c in
                    HStack(spacing: 14) {
                        LabAvatar(name: c.name, size: 48)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(c.name)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(textPrimary)
                            Text(c.persona)
                                .font(.system(size: 15))
                                .foregroundStyle(textTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Text(c.chats > 0 ? "\(c.chats) 段" : "还没聊过")
                            .font(.system(size: 12))
                            .foregroundStyle(textTertiary)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(surface)
                }
            } header: {
                Text("角色")
                    .font(.system(size: 11, weight: .medium))
                    .tracking(0.6)
                    .foregroundStyle(textTertiary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(LabBackground())
        .navigationTitle("通讯录")
        .navigationBarTitleDisplayMode(.large)
    }
}
