import SwiftUI

/// 聊天页 —— 设计实验室的核心屏。
///
/// ## 这一屏在试什么
/// 1. **角色专属色**：用户气泡用角色色，不是全 App 一个紫
/// 2. **时段问候**：标题栏副标题随一天变化
/// 3. **typing 三点**：有节奏的呼吸，`reduceMotion` 时静止
/// 4. **消息分组**：同角色连续消息收紧间距，只有最后一条带尾巴
/// 5. **发送反馈**：气泡轻微上浮
struct LabChatView: View {
    let conversation: LabConversation

    @State private var draft = ""
    @State private var messages: [LabMessage] = []
    @State private var isTyping = false
    @State private var sendPulse = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var characterColor: Color {
        LabTheme.characterColor(conversation.name)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if messages.isEmpty {
                            LabEmptyChat(conversation: conversation)
                        } else {
                            ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                                let previous = index > 0 ? messages[index - 1] : nil
                                let next = index + 1 < messages.count ? messages[index + 1] : nil

                                if showsTimeDivider(previous: previous, current: message) {
                                    LabTimeDivider(date: message.timestamp)
                                }

                                LabBubbleRow(
                                    message: message,
                                    characterName: conversation.name,
                                    characterColor: characterColor,
                                    isFirstOfGroup: previous?.isFromUser != message.isFromUser,
                                    isLastOfGroup: next?.isFromUser != message.isFromUser
                                )
                                .id(message.id)
                            }

                            if isTyping {
                                LabTypingIndicator(color: characterColor)
                                    .padding(.leading, 16)
                                    .padding(.vertical, 6)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            LabComposer(
                draft: $draft,
                characterColor: characterColor,
                onSend: send
            )
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(conversation.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(LabTheme.timeGreeting())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            messages = conversation.messages
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let message = LabMessage(text: text, isFromUser: true, timestamp: Date())
        messages.append(message)
        draft = ""

        // 发送反馈：气泡轻微上浮后归位（reduceMotion 时不做）
        if !reduceMotion {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                sendPulse.toggle()
            }
        }

        // 模拟对方回复
        isTyping = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            isTyping = false
            let reply = LabMessage(
                text: "我在呢。你刚才说的，我记住了。",
                isFromUser: false,
                timestamp: Date()
            )
            messages.append(reply)
        }
    }

    private func showsTimeDivider(previous: LabMessage?, current: LabMessage) -> Bool {
        guard let previous else { return true }
        return current.timestamp.timeIntervalSince(previous.timestamp) >= 5 * 60
    }
}

// MARK: - 空态

/// 空态：**她在那儿**，不是一个通用图标。
struct LabEmptyChat: View {
    let conversation: LabConversation

    private let prompts = ["在吗？", "今天过得怎么样？", "给我讲件你今天遇到的小事"]

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 40)

            LabAvatar(
                name: conversation.name,
                size: 72,
                color: LabTheme.characterColor(conversation.name)
            )

            VStack(spacing: 6) {
                Text(conversation.name)
                    .font(.title3.weight(.semibold))
                Text("还没聊过。说点什么开始吧。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 0) {
                ForEach(Array(prompts.enumerated()), id: \.offset) { index, prompt in
                    Button {
                        // 实验室里只做视觉；点击无副作用
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "bubble.left")
                                .font(.body)
                                .foregroundStyle(LabTheme.characterColor(conversation.name))
                            Text(prompt)
                                .font(.body)
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < prompts.count - 1 {
                        Divider().padding(.leading, 44)
                    }
                }
            }
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .padding(.horizontal, 20)

            Spacer(minLength: 40)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 460)
    }
}

// MARK: - 气泡

struct LabBubbleRow: View {
    let message: LabMessage
    let characterName: String
    let characterColor: Color
    let isFirstOfGroup: Bool
    let isLastOfGroup: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.isFromUser {
                Spacer(minLength: 60)
            } else {
                // 组头显示头像，组内留白（系统「信息」的做法）
                if isFirstOfGroup {
                    LabAvatar(name: characterName, size: 28, color: characterColor)
                } else {
                    Color.clear.frame(width: 28, height: 1)
                }
            }

            Text(message.text)
                .font(.body)
                .foregroundStyle(message.isFromUser ? .white : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    message.isFromUser
                        ? characterColor
                        : Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )

            if message.isFromUser {
                Color.clear.frame(width: 4)
            } else {
                Spacer(minLength: 60)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, isFirstOfGroup ? 8 : 2)
        .padding(.bottom, isLastOfGroup ? 4 : 0)
    }
}

// MARK: - 时间分隔线

struct LabTimeDivider: View {
    let date: Date

    var body: some View {
        Text(LabTimeText.relative(date))
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.top, 16)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - typing

/// 三个点依次呼吸。`reduceMotion` 时为静止的三点。
struct LabTypingIndicator: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(color.opacity(opacity(for: index)))
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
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
            ? (index == 0 ? 0.9 : 0.3)
            : (index == 2 ? 0.9 : 0.3)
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
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                // 实验室占位
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            TextField("发消息", text: $draft, axis: .vertical)
                .font(.body)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .focused($focused)
                .submitLabel(.send)

            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(
                        canSend ? characterColor : Color(uiColor: .systemGray3),
                        in: Circle()
                    )
                    .animation(.easeOut(duration: 0.2), value: canSend)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .frame(width: 44, height: 44)
            .accessibilityLabel("发送")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            Rectangle()
                .fill(.bar)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(uiColor: .separator))
                .frame(height: 0.5)
        }
    }
}
