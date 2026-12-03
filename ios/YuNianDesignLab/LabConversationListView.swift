import SwiftUI

/// 会话列表 —— 设计实验室第一屏。
///
/// 目标：在纯系统 `List` 的基础上，用细节让它有"产品感"：
/// 真实头像、等高的行、未读蓝点、时间语义化（今天/昨天/周三）。
struct LabConversationListView: View {
    @ObservedObject var store: LabStore
    @State private var searchText = ""

    private var filtered: [LabConversation] {
        guard !searchText.isEmpty else { return store.conversations }
        return store.conversations.filter {
            $0.name.localizedStandardContains(searchText) ||
            $0.preview.localizedStandardContains(searchText)
        }
    }

    var body: some View {
        List {
            if filtered.isEmpty {
                ContentUnavailableView(
                    "没有找到",
                    systemImage: "magnifyingglass",
                    description: Text("换个关键词试试")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filtered) { conversation in
                    NavigationLink {
                        LabChatView(conversation: conversation)
                    } label: {
                        LabConversationRow(conversation: conversation)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("消息")
        .searchable(text: $searchText, prompt: "搜索")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    // 实验室占位
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("新建对话")
            }
        }
    }
}

// MARK: - 行

struct LabConversationRow: View {
    let conversation: LabConversation

    private var color: Color { LabTheme.characterColor(conversation.name) }

    var body: some View {
        HStack(spacing: 12) {
            LabAvatar(name: conversation.name, size: 48, color: color)

            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.name)
                    .font(.body)
                    .fontWeight(conversation.unread ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(conversation.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 6) {
                Text(LabTimeText.relative(conversation.timestamp))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()

                if conversation.unread {
                    Circle()
                        .fill(color)
                        .frame(width: 10, height: 10)
                }
            }
            .frame(minHeight: 40, alignment: .top)
            .layoutPriority(1)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 头像

/// 头像：有图用图，没图用「名字首字 + 角色色」的圆形。
///
/// ⚠️ 顺序必须是 `frame` → `scaledToFill` 之前的父级已有确定尺寸，
/// 否则图片按原始尺寸撑开再被裁掉（生产代码踩过这个坑）。
struct LabAvatar: View {
    let name: String
    var size: CGFloat = 44
    var color: Color = LabTheme.accent

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.9), color.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Text(String(name.prefix(1)))
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - 时间文案

enum LabTimeText {
    /// 今天 → 「14:32」；昨天 → 「昨天」；更早 → 「周三」；一周以上 → 「12/3」
    static func relative(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "昨天"
        }
        let days = cal.dateComponents([.day], from: date, to: Date()).day ?? 0
        if days < 7 {
            let weekday = cal.component(.weekday, from: date)
            return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][weekday - 1]
        }
        return date.formatted(.dateTime.month(.defaultDigits).day())
    }
}
