import SwiftUI

/// 会话列表 —— Aru 风格。
///
/// ## 与系统 List 的区别
/// - 不用 `List`：Aru 用**大留白 + 细边框卡片**，不是系统分组列表
/// - 每段对话是一张卡，卡间 12pt
/// - 大号轻字重标题「消息」，下面一行极小的元信息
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
        ScrollView {
            VStack(alignment: .leading, spacing: LabTheme.sectionGap) {
                // 页头：大号轻字重标题 + 元信息
                VStack(alignment: .leading, spacing: 6) {
                    Text("消息")
                        .font(LabTheme.heroFont(32))
                        .foregroundStyle(LabTheme.textPrimary)
                    Text("\(store.conversations.count) 段对话 · \(LabTheme.timeGreeting())")
                        .font(LabTheme.meta)
                        .foregroundStyle(LabTheme.textTertiary)
                }
                .padding(.horizontal, LabTheme.pageMargin)
                .padding(.top, 8)

                // 会话卡
                VStack(spacing: 10) {
                    ForEach(filtered) { conversation in
                        NavigationLink {
                            LabChatView(conversation: conversation)
                        } label: {
                            LabConversationCard(conversation: conversation)
                        }
                        .buttonStyle(.plain)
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

// MARK: - 会话卡

struct LabConversationCard: View {
    let conversation: LabConversation
    private var color: Color { LabTheme.characterColor(conversation.name) }

    var body: some View {
        HStack(spacing: 14) {
            LabAvatar(name: conversation.name, size: 46, color: color)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(conversation.name)
                        .font(LabTheme.cardTitle)
                        .foregroundStyle(LabTheme.textPrimary)

                    if conversation.unread {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                    }
                }

                Text(conversation.preview)
                    .font(LabTheme.subhead)
                    .foregroundStyle(LabTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(LabTimeText.relative(conversation.timestamp))
                .font(LabTheme.meta)
                .foregroundStyle(LabTheme.textTertiary)
                .monospacedDigit()
        }
        .padding(.horizontal, LabTheme.cardPadding)
        .padding(.vertical, 16)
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
