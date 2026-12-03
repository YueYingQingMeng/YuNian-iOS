import SwiftUI

/// 聊天页 —— Aru 风格。
///
/// ## 核心区别（与系统「信息」不同）
/// Aru 的聊天**不对称**：
/// - **AI 的话是文字**，直接浮在画布上（不套气泡），像文章
/// - **用户的话是气泡**，右侧，角色色底
///
/// 这种不对称才有"在听一个人说话"的感觉；两边都是气泡只是"发消息"。
struct LabChatView: View {
    let conversation: LabConversation

    @State private var draft = ""
    @State private var messages: [LabMessage] = []
    @State private var isTyping = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var color: Color { LabTheme.characterColor(conversation.name) }

    var body: some View {
        ZStack {
            LabCanvas()

            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if messages.isEmpty {
                                LabEmptyChat(conversation: conversation)
                            } else {
                                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                                    let previous = index > 0 ? messages[index - 1] : nil
                                    let next = index + 1 < messages.count ? messages[index + 1] : nil

                                    if showsTimeDivider(previous: previous, current: message) {
                                        LabTimeDivider(date: message.timestamp)
                                    }

                                    LabMessageRow(
                                        message: message,
                                        characterName: conversation.name,
                                        characterColor: color,
                                        isFirstOfGroup: previous?.isFromUser != message.isFromUser,
                                        isLastOfGroup: next?.isFromUser != message.isFromUser
                                    )
                                    .id(message.id)
                                }

                                if isTyping {
                                    LabTypingIndicator(color: color)
                                        .padding(.horizontal, LabTheme.pageMargin)
                                        .padding(.top, 6)
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(.bottom)
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                LabComposer(draft: $draft, characterColor: color, onSend: send)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(conversation.name)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(LabTheme.textPrimary)
                    Text(LabTheme.timeGreeting())
                        .font(.system(size: 11))
                        .foregroundStyle(LabTheme.textTertiary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    // 占位
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(LabTheme.textSecondary)
                }
                .accessibilityLabel("更多")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        // 导航栏与画布同色：否则浅色导航栏与深色内容割裂。
        .toolbarBackground(LabTheme.canvas, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .preferredColorScheme(.dark)
        .onAppear { messages = conversation.messages }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        messages.append(LabMessage(text: text, isFromUser: true, timestamp: Date()))
        draft = ""

        isTyping = true
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            isTyping = false
            messages.append(
                LabMessage(text: "我在呢。你刚才说的，我记住了。",
                           isFromUser: false,
                           timestamp: Date())
            )
        }
    }

    private func showsTimeDivider(previous: LabMessage?, current: LabMessage) -> Bool {
        guard let previous else { return true }
        return current.timestamp.timeIntervalSince(previous.timestamp) >= 5 * 60
    }
}

// MARK: - 消息行

/// 一条消息。
///
/// - AI：左侧，**无气泡**，文字直接浮在画布上，左侧留 2pt 角色色竖线作为"说话人"标记
/// - 用户：右侧，角色色气泡
struct LabMessageRow: View {
    let message: LabMessage
    let characterName: String
    let characterColor: Color
    let isFirstOfGroup: Bool
    let isLastOfGroup: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if message.isFromUser {
                Spacer(minLength: 56)
                userBubble
                Color.clear.frame(width: 2)
            } else {
                aiText
                Spacer(minLength: 32)
            }
        }
        .padding(.horizontal, LabTheme.pageMargin)
        .padding(.top, isFirstOfGroup ? 18 : 6)
    }

    private var userBubble: some View {
        Text(message.text)
            .font(LabTheme.body)
            .foregroundStyle(.white.opacity(0.96))
            .lineSpacing(3)
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(characterColor.opacity(0.55))
            )
    }

    private var aiText: some View {
        HStack(alignment: .top, spacing: 10) {
            // 组头显示头像；组内用同宽占位保持对齐
            if isFirstOfGroup {
                LabAvatar(name: characterName, size: 26, color: characterColor)
                    .padding(.top, 2)
            } else {
                Color.clear.frame(width: 26, height: 1)
            }

            Text(message.text)
                .font(LabTheme.body)
                .foregroundStyle(LabTheme.textPrimary)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 空态

struct LabEmptyChat: View {
    let conversation: LabConversation

    private let prompts = ["在吗？", "今天过得怎么样？", "给我讲件你今天遇到的小事"]

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 48)

            LabAvatar(
                name: conversation.name,
                size: 64,
                color: LabTheme.characterColor(conversation.name)
            )

            VStack(spacing: 6) {
                Text(conversation.name)
                    .font(LabTheme.heroFont(24))
                    .foregroundStyle(LabTheme.textPrimary)
                Text("还没聊过。说点什么开始吧。")
                    .font(LabTheme.subhead)
                    .foregroundStyle(LabTheme.textTertiary)
            }

            VStack(spacing: 8) {
                ForEach(Array(prompts.enumerated()), id: \.offset) { _, prompt in
                    Button {
                        // 占位
                    } label: {
                        HStack(spacing: 10) {
                            Text(prompt)
                                .font(LabTheme.body)
                                .foregroundStyle(LabTheme.textPrimary)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LabTheme.textTertiary)
                        }
                        .padding(.horizontal, LabTheme.cardPadding)
                        .padding(.vertical, 15)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(LabTheme.card)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(LabTheme.cardStroke, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, LabTheme.pageMargin)

            Spacer(minLength: 48)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 480)
    }
}

// MARK: - 时间分隔线

struct LabTimeDivider: View {
    let date: Date

    var body: some View {
        Text(LabTimeText.relative(date))
            .font(LabTheme.meta)
            .foregroundStyle(LabTheme.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
            .padding(.bottom, 4)
    }
}

// MARK: - typing

struct LabTypingIndicator: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(color.opacity(opacity(for: index)))
                    .frame(width: 6, height: 6)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                phase = 1
            }
        }
    }

    private func opacity(for index: Int) -> Double {
        guard !reduceMotion else { return 0.5 }
        return phase == 0
            ? (index == 0 ? 0.9 : 0.25)
            : (index == 2 ? 0.9 : 0.25)
    }
}

// MARK: - 输入栏

struct LabComposer: View {
    @Binding var draft: String
    let characterColor: Color
    let onSend: () -> Void

    @FocusState private var focused: Bool

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button {
                // 占位
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(LabTheme.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(LabTheme.card))
                    .overlay(Circle().strokeBorder(LabTheme.cardStroke, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            TextField("", text: $draft, prompt: Text("说点什么…").foregroundStyle(LabTheme.textTertiary), axis: .vertical)
                .font(LabTheme.body)
                .foregroundStyle(LabTheme.textPrimary)
                .lineLimit(1...5)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LabTheme.card)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(LabTheme.cardStroke, lineWidth: 1)
                        )
                )
                .focused($focused)
                .submitLabel(.send)

            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(canSend ? LabTheme.canvas : LabTheme.textTertiary)
                    .frame(width: 36, height: 36)
                    .background(
                        Circle().fill(canSend ? characterColor : LabTheme.card)
                    )
                    .animation(.easeOut(duration: 0.2), value: canSend)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .frame(width: 44, height: 44)
            .accessibilityLabel("发送")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            Rectangle()
                .fill(LabTheme.canvas.opacity(0.94))
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.05))
                .frame(height: 0.5)
        }
    }
}
