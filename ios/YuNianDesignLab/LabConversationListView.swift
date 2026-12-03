import SwiftUI

/// 会话列表。
///
/// ## 为什么用系统 `.insetGrouped` 而不是 `.plain` + 自绘行
/// 上一版用 `.plain` + `listRowBackground` 手动换色，结果：
/// 搜索框和标题被 UIKit appearance hack 弄丢、行背景变成刺眼纯白。
/// 系统 `.insetGrouped` 自己处理分组卡片、圆角、分隔线、搜索框底色 ——
/// 只需要 `scrollContentBackground(.hidden)` + 背景色就能融进画布。
struct LabConversationListView: View {
    @ObservedObject var store: LabStore
    @State private var searchText = ""

    @Environment(\.colorScheme) private var scheme

    private var textPrimary: Color {
        scheme == .dark ? LabTheme.darkTextPrimary : LabTheme.lightTextPrimary
    }
    private var textSecondary: Color {
        scheme == .dark ? LabTheme.darkTextSecondary : LabTheme.lightTextSecondary
    }
    private var textTertiary: Color {
        scheme == .dark ? LabTheme.darkTextTertiary : LabTheme.lightTextTertiary
    }
    private var rowBackground: Color {
        scheme == .dark ? LabTheme.darkSurface : LabTheme.lightElevated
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
                .listRowBackground(rowBackground)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(LabBackground())
        .navigationTitle("消息")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索")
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
