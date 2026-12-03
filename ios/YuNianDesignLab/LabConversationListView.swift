import SwiftUI

/// 会话列表 —— 按 Prompt：**用 `List`，不自绘行**。
///
/// 会话列表用 `.plain`，分隔线左缩进 80pt（头像 48 + 间距 16 + 边距 16）。
struct LabConversationListView: View {
    @ObservedObject var store: LabStore
    @State private var searchText = ""
    @Environment(\.colorScheme) private var scheme
    @Environment(\.labPeriod) private var period

    private var textPrimary: Color {
        scheme == .dark ? LabTheme.darkTextPrimary : LabTheme.lightTextPrimary
    }
    private var textSecondary: Color {
        scheme == .dark ? LabTheme.darkTextSecondary : LabTheme.lightTextSecondary
    }
    private var textTertiary: Color {
        scheme == .dark ? LabTheme.darkTextTertiary : LabTheme.lightTextTertiary
    }

    private var filtered: [LabConversation] {
        guard !searchText.isEmpty else { return store.conversations }
        return store.conversations.filter {
            $0.name.localizedStandardContains(searchText) ||
            $0.preview.localizedStandardContains(searchText)
        }
    }

    var body: some View {
        List {
            ForEach(filtered) { conversation in
                NavigationLink {
                    LabChatView(conversation: conversation)
                } label: {
                    LabConversationRow(
                        conversation: conversation,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        textTertiary: textTertiary
                    )
                }
                // 行背景用 elevated（浅色下更白），否则和页面底色几乎同色、没有层次
                .listRowBackground(
                    scheme == .dark ? LabTheme.darkSurface : LabTheme.lightElevated
                )
                .listRowSeparatorTint(
                    scheme == .dark ? LabTheme.darkHairline : LabTheme.lightHairline
                )
                .listRowSeparator(.visible, edges: .bottom)
                // 分隔线左缩进 80pt
                .alignmentGuide(.listRowSeparatorLeading) { _ in 80 }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(LabBackground())
        .navigationTitle("消息")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索")
        // 导航栏与画布同色。⚠️ 必须按当前外观取色 ——
        // 之前写死 `darkBG` + `.toolbarColorScheme(.dark)`，
        // 浅色模式下导航栏变黑，与米色内容完全割裂。
        .toolbarBackground(
            scheme == .dark ? LabTheme.darkBG(period) : LabTheme.lightBG(period),
            for: .navigationBar
        )
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(scheme == .dark ? .dark : .light, for: .navigationBar)
    }
}

// MARK: - 行

struct LabConversationRow: View {
    let conversation: LabConversation
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color

    var body: some View {
        HStack(spacing: 12) {
            LabAvatar(name: conversation.name, size: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.name)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(textPrimary)

                Text(conversation.preview)
                    .font(.system(size: 15))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                Text(LabTimeText.relative(conversation.timestamp))
                    .font(.system(size: 12))
                    .foregroundStyle(textTertiary)
                    .monospacedDigit()

                if conversation.unread {
                    Circle()
                        .fill(textTertiary)
                        .frame(width: 7, height: 7)
                }
            }
            .frame(minHeight: 38, alignment: .top)
        }
        .padding(.vertical, 6)
    }
}

// MARK: - 时间文案

enum LabTimeText {
    static func relative(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) { return "昨天" }
        let days = cal.dateComponents([.day], from: date, to: Date()).day ?? 0
        if days < 7 {
            let weekday = cal.component(.weekday, from: date)
            return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][weekday - 1]
        }
        return date.formatted(.dateTime.month(.defaultDigits).day())
    }
}
