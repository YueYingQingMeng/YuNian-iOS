import SwiftUI

/// 聊天页 —— 按 Prompt 实现。
///
/// ## 关键规格
/// - 两侧都是**气泡**（不是 Aru 的不对称）
/// - 气泡圆角 20（continuous），同发送者连续消息相邻侧 6pt
/// - 气泡最大宽度 82%，辅助字号下 92%
/// - 同发送者间距 3pt，换发送者 12pt，时间分隔上下各 24pt
/// - 头像只在 AI 连续消息的**最后一条**左下角显示（28pt）
/// - **记忆线索**（特征 C）：AI 气泡下方一行，5pt 强调色圆点 + 12pt 三级色
/// - 思考过程**不放进气泡**：气泡上方一行 13pt 三级色
struct LabChatView: View {
    let conversation: LabConversation

    @State private var draft = ""
    @State private var messages: [LabMessage] = []
    @State private var isTyping = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }
    private var maxBubbleWidth: CGFloat { isAccessibilitySize ? 0.92 : 0.82 }

    private var textPrimary: Color {
        scheme == .dark ? LabTheme.darkTextPrimary : LabTheme.lightTextPrimary
    }
    private var textSecondary: Color {
        scheme == .dark ? LabTheme.darkTextSecondary : LabTheme.lightTextSecondary
    }
    private var textTertiary: Color {
        scheme == .dark ? LabTheme.darkTextTertiary : LabTheme.lightTextTertiary
    }
    private var surface: Color {
        scheme == .dark ? LabTheme.darkSurface : LabTheme.lightSurface
    }
    private var bubbleStroke: Color {
        scheme == .dark ? LabTheme.darkBubbleStroke : LabTheme.lightBubbleStroke
    }
    private var accent: Color {
        let h = LabTheme.CharacterHue.forName(conversation.name).rawValue
        return scheme == .dark ? LabTheme.darkAccent(hue: h)
                               : LabTheme.lightAccent(hue: h)
    }
    private var userBubbleColor: Color {
        let h = LabTheme.CharacterHue.forName(conversation.name).rawValue
        return scheme == .dark ? LabTheme.darkUserBubble(hue: h)
                               : LabTheme.lightUserBubble(hue: h)
    }
    private var userBubbleText: Color {
        scheme == .dark ? LabTheme.darkUserBubbleText : LabTheme.lightUserBubbleText
    }

    var body: some View {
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
                                    LabTimeDivider(date: message.timestamp, color: textTertiary)
                                }

                                LabMessageRow(
                                    message: message,
                                    characterName: conversation.name,
                                    surface: surface,
                                    bubbleStroke: bubbleStroke,
                                    textPrimary: textPrimary,
                                    textTertiary: textTertiary,
                                    accent: accent,
                                    userBubbleColor: userBubbleColor,
                                    userBubbleText: userBubbleText,
                                    maxBubbleWidth: maxBubbleWidth,
                                    isFirstOfGroup: previous?.isFromUser != message.isFromUser,
                                    isLastOfGroup: next?.isFromUser != message.isFromUser
                                )
                                .id(message.id)
                            }

                            if isTyping {
                                LabTypingIndicator(accent: accent)
                                    .padding(.horizontal, LabTheme.bubbleMargin)
                                    .padding(.top, 8)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            LabComposer(
                draft: $draft,
                accent: accent,
                surface: scheme == .dark ? LabTheme.darkElevated : LabTheme.lightElevated,
                hairline: scheme == .dark ? LabTheme.darkHairline : LabTheme.lightHairline,
                textPrimary: textPrimary,
                textTertiary: textTertiary,
                isGenerating: isTyping,
                onSend: send,
                onStop: { isTyping = false }
            )
        }
        .background(LabBackground())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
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
                           timestamp: Date(),
                           memoryHint: "记得 · 你说过最近项目很多")
            )
        }
    }

    private func showsTimeDivider(previous: LabMessage?, current: LabMessage) -> Bool {
        guard let previous else { return true }
        return current.timestamp.timeIntervalSince(previous.timestamp) >= 5 * 60
    }
}

// MARK: - 消息行

struct LabMessageRow: View {
    let message: LabMessage
    let characterName: String
    let surface: Color
    let bubbleStroke: Color
    let textPrimary: Color
    let textTertiary: Color
    let accent: Color
    let userBubbleColor: Color
    let userBubbleText: Color
    let maxBubbleWidth: CGFloat
    let isFirstOfGroup: Bool
    let isLastOfGroup: Bool

    private var bubbleMaxWidth: CGFloat {
        // 用屏幕宽度的比例；UIScreen.main.bounds 在这里足够（实验室原型）
        UIScreen.main.bounds.width * maxBubbleWidth - LabTheme.bubbleMargin * 2 - 40
    }

    private var shape: UnevenRoundedRectangle {
        let r = LabTheme.bubbleRadius
        let t = LabTheme.bubbleTailRadius
        // 同发送者连续消息：相邻一侧收窄到 6pt
        let topLeading = message.isFromUser ? r : (isFirstOfGroup ? r : t)
        let bottomLeading = message.isFromUser ? r : (isLastOfGroup ? r : t)
        let topTrailing = message.isFromUser ? (isFirstOfGroup ? r : t) : r
        let bottomTrailing = message.isFromUser ? (isLastOfGroup ? r : t) : r
        return UnevenRoundedRectangle(
            topLeadingRadius: topLeading,
            bottomLeadingRadius: bottomLeading,
            bottomTrailingRadius: bottomTrailing,
            topTrailingRadius: topTrailing,
            style: .continuous
        )
    }

    var body: some View {
        VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 5) {
            // 思考过程：不放进气泡，气泡上方一行
            if let seconds = message.reasoningSeconds, !message.isFromUser {
                Text("思考了 \(seconds) 秒 ›")
                    .font(.system(size: 13))
                    .foregroundStyle(textTertiary)
            }

            // 气泡。头像用 overlay 挂在气泡左下角外侧 ——
            // 放 HStack 里会被气泡宽度挤掉（试过，红块都看不见）。
            if message.isFromUser {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    bubble
                }
            } else {
                HStack(spacing: 0) {
                    bubble
                        .overlay(alignment: .bottomLeading) {
                            if isLastOfGroup {
                                LabAvatar(name: characterName, size: 28)
                                    .offset(x: -34, y: 0)
                            }
                        }
                        .padding(.leading, 34)
                    Spacer(minLength: 0)
                }
            }

            // 记忆线索：气泡下方一行（与气泡左边缘对齐）
            if let hint = message.memoryHint {
                HStack(spacing: 5) {
                    Circle()
                        .fill(accent.opacity(0.7))
                        .frame(width: 5, height: 5)
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, message.isFromUser ? 0 : 34)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, LabTheme.bubbleMargin)
        .padding(.top, isFirstOfGroup ? LabTheme.newSenderGap : LabTheme.sameSenderGap)
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
    }

    private var bubble: some View {
        Text(message.text)
            .font(.system(size: 17))
            .lineSpacing(8)   // 行高 25（17pt 字号 + 8）
            .foregroundStyle(message.isFromUser ? userBubbleText : textPrimary)
            .padding(.horizontal, LabTheme.bubblePaddingH)
            .padding(.vertical, LabTheme.bubblePaddingV)
            .background(
                shape
                    .fill(message.isFromUser ? userBubbleColor : surface)
                    .overlay(shape.strokeBorder(bubbleStroke, lineWidth: 0.5))
            )
            // 最大宽度 82%（辅助字号 92%）：
            // 用 frame 限制气泡自身，不要用 containerRelativeFrame
            // —— 后者会把容器撑到指定宽度，气泡就变成整行。
            .frame(maxWidth: bubbleMaxWidth, alignment: message.isFromUser ? .trailing : .leading)
    }
}

// MARK: - 空态

struct LabEmptyChat: View {
    let conversation: LabConversation
    @Environment(\.colorScheme) private var scheme

    private var textPrimary: Color {
        scheme == .dark ? LabTheme.darkTextPrimary : LabTheme.lightTextPrimary
    }
    private var textTertiary: Color {
        scheme == .dark ? LabTheme.darkTextTertiary : LabTheme.lightTextTertiary
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 60)
            LabAvatar(name: conversation.name, size: 80)
            Text(openingLine)
                .font(.system(size: 17))
                .foregroundStyle(textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer(minLength: 60)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 420)
    }

    private var openingLine: String {
        switch conversation.name {
        case "阿澈": return "你来啦。今天想聊点什么？"
        default:     return "我在呢。想说什么都可以。"
        }
    }
}

// MARK: - 时间分隔

struct LabTimeDivider: View {
    let date: Date
    let color: Color

    var body: some View {
        Text(LabTimeText.relative(date))
            .font(.system(size: 12))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.top, LabTheme.dividerGap)
            .padding(.bottom, 8)
    }
}

// MARK: - typing

/// 3 个 6pt 圆点，透明度 0.35↔1.0，错相 0.18s，周期 1.4s。
struct LabTypingIndicator: View {
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 4) {
            if reduceMotion {
                Text("正在输入")
                    .font(.system(size: 12))
                    .foregroundStyle(accent.opacity(0.7))
            } else {
                ForEach(0..<3) { index in
                    Circle()
                        .fill(accent.opacity(opacity(for: index)))
                        .frame(width: 6, height: 6)
                }
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                phase = 1
            }
        }
    }

    private func opacity(for index: Int) -> Double {
        guard !reduceMotion else { return 0.7 }
        return phase == 0
            ? (index == 0 ? 1.0 : 0.35)
            : (index == 2 ? 1.0 : 0.35)
    }
}

// MARK: - 输入栏

/// 实色（不用玻璃），填充 elevated + 0.5pt hairline，最小高度 40，圆角 20。
/// 右侧按钮**位置固定**：空 = 麦克风，有内容 = arrow.up（强调色填充），生成中 = 停止。
struct LabComposer: View {
    @Binding var draft: String
    let accent: Color
    let surface: Color
    let hairline: Color
    let textPrimary: Color
    let textTertiary: Color
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    @FocusState private var focused: Bool

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            // 左侧 32pt 圆形「+」
            Button {
                // 占位
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(textTertiary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(surface))
                    .overlay(Circle().strokeBorder(hairline, lineWidth: 0.5))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            TextField("", text: $draft,
                      prompt: Text("说点什么…").foregroundStyle(textTertiary),
                      axis: .vertical)
                .font(.system(size: 17))
                .foregroundStyle(textPrimary)
                .lineLimit(1...6)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 40)
                .background(
                    RoundedRectangle(cornerRadius: LabTheme.composerRadius, style: .continuous)
                        .fill(surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: LabTheme.composerRadius, style: .continuous)
                                .strokeBorder(hairline, lineWidth: 0.5)
                        )
                )
                .focused($focused)
                .submitLabel(.send)

            // 右侧 32pt 按钮：位置固定，只换图标与底色
            Button {
                if isGenerating { onStop() } else if canSend { onSend() }
            } label: {
                ZStack {
                    Circle()
                        .fill(iconBackground)
                        .frame(width: 32, height: 32)

                    Image(systemName: iconName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(iconForeground)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isGenerating && !canSend)
            .accessibilityLabel(isGenerating ? "停止生成" : (canSend ? "发送" : "语音"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            (isGenerating ? surface : surface.opacity(0.96))
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(hairline).frame(height: 0.5)
        }
    }

    private var iconName: String {
        if isGenerating { return "stop.fill" }
        return canSend ? "arrow.up" : "mic"
    }

    private var iconBackground: Color {
        if isGenerating { return accent.opacity(0.16) }
        return canSend ? accent : surface
    }

    private var iconForeground: Color {
        if isGenerating { return accent }
        return canSend ? Color(hex: 0x1A1510) : textTertiary
    }
}
