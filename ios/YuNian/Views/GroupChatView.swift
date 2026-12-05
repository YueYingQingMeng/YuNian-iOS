import SwiftUI

/// 群聊页（第 276 轮）。
///
/// # 为什么不复用 `ChatView`
///
/// `ChatViewContent` 有 1600 行，深度绑定「一个角色 + 一个 `ChatViewModel`」：
/// 输入栏、工具确认、账本、多选、表情、语音播放全在里面。
/// 把它改成"单聊/群聊通用容器"会牵动每一个分支 —— 而群聊第一版只需要
/// **发消息 + 看发言 + 区分说话人**。
///
/// 所以这里是一份轻量实现。代价是表情/图片/账本在群聊里暂时没有；
/// 好处是单聊那 1600 行一行没动，不会被群聊的需求带出回归。
///
/// # 轮转怎么发生
///
/// 用户发一句 → 写入群会话 → **依次**给每个成员调 `ChatSession.send`。
///
/// 串行是硬要求：并发时后一个角色拿到的历史快照不包含前一个的发言，
/// 群里看起来就是"各说各的"。见 `GroupChatOrchestrator` 的注释。
struct GroupChatView: View {

    let groupId: Int64

    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var scheme

    @State private var groupName = ""
    @State private var members: [GroupChatOrchestrator.Member] = []
    @State private var history: [MessageRepository.HistoryRow] = []
    @State private var draft = ""
    @State private var running = false
    @State private var notice: String?
    /// 已经轮转过几轮 —— 决定这一轮从谁开始（见 `speakingOrder`）。
    @State private var turnIndex = 0

    var body: some View {
        let c = YNTheme.palette(scheme)
        return VStack(spacing: 0) {
            messageList(c)
            composer(c)
        }
        .background(YNCanvas())
        .navigationTitle(groupName.isEmpty ? "群聊" : groupName)
        .navigationBarTitleDisplayMode(.inline)
        .tint(c.accent)
        .onAppear(perform: reload)
    }

    // MARK: - 消息列表

    private func messageList(_ c: YNTheme.Palette) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if history.isEmpty {
                        // 空态给**出路**：这一屏唯一要做的事就是开口。
                        VStack(spacing: 8) {
                            Image(systemName: "person.3")
                                .font(.largeTitle)
                                .foregroundStyle(c.textTertiary)
                            Text("群里有 \(members.count) 位")
                                .font(.subheadline)
                                .foregroundStyle(c.textSecondary)
                            Text(members.map(\.name).joined(separator: "、"))
                                .font(.caption)
                                .foregroundStyle(c.textTertiary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    }

                    ForEach(history, id: \.messageId) { row in
                        messageRow(row, c).id(row.messageId)
                    }

                    if running {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text("正在回应…")
                                .font(.caption)
                                .foregroundStyle(c.textTertiary)
                        }
                        .padding(.horizontal, 16)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 12)
            }
            .onChange(of: history.count) { _, _ in
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: running) { _, _ in
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    /// 一条群消息。**必须显示说话人名字** —— 群里只有气泡看不出是谁。
    private func messageRow(_ row: MessageRepository.HistoryRow,
                            _ c: YNTheme.Palette) -> some View {
        let isUser = row.isFromUser
        let sender = isUser ? "我" : name(for: row)
        return VStack(alignment: .leading, spacing: 3) {
            Text(sender)
                .font(.caption2)
                .foregroundStyle(c.textTertiary)
                .padding(.horizontal, 18)

            HStack {
                if isUser { Spacer(minLength: 60) }
                Text(row.content)
                    .font(.body)
                    .foregroundStyle(isUser ? c.onAccent : c.textPrimary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(isUser ? c.accent : c.surface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: UIScreen.main.bounds.width * 0.78,
                           alignment: isUser ? .trailing : .leading)
                if !isUser { Spacer(minLength: 60) }
            }
            .padding(.horizontal, 16)
        }
    }

    /// 群消息的 `senderId` 记的是发言成员的 companionId ——
    /// 名字从预先读好的成员表里查，不逐条查库。
    /// 群消息的发言者名字。
    ///
    /// `senderId` 由 `ChatSession` 在落库时写入（发言成员 id）。
    /// 老数据 / 备份恢复来的行可能是 0 —— 那种情况退回「成员」而不是瞎猜一个，
    /// 也不能显示空白（一行没有名字的气泡比"成员"更让人困惑）。
    private func name(for row: MessageRepository.HistoryRow) -> String {
        guard row.senderId != 0 else { return "成员" }
        return members.first { $0.id == row.senderId }?.name ?? "成员"
    }

    // MARK: - 输入栏

    private func composer(_ c: YNTheme.Palette) -> some View {
        VStack(spacing: 0) {
            Divider().opacity(0.4)
            if let notice {
                Text(notice)
                    .font(.caption2)
                    .foregroundStyle(c.textTertiary)
                    .padding(.top, 6)
            }
            HStack(spacing: 10) {
                TextField("说点什么…", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(c.surface,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(canSend ? c.accent : c.textTertiary)
                }
                .disabled(!canSend)
                .accessibilityLabel("发送")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.regularMaterial)
    }

    private var canSend: Bool {
        !running && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 数据

    private func reload() {
        guard let database = environment.database else { return }
        let repository = ConversationRepository(database: database)

        // 群名与成员
        if let groups = try? repository.groupRows(),
           let group = groups.first(where: { $0.groupId == groupId }) {
            groupName = group.name
        }
        let ids = (try? repository.groupMemberIds(groupId: groupId)) ?? []
        let allCompanions = (try? environment.companions?.fetchAll()) ?? []
        members = ids.compactMap { id in
            allCompanions.first { $0.id == id }.map {
                GroupChatOrchestrator.Member(id: $0.id, name: $0.name)
            }
        }

        history = (try? environment.messages?.history(
            conversationId: groupId, type: .group, limit: 200
        )) ?? []
    }

    // MARK: - 发送与轮转

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running, let database = environment.database else { return }

        draft = ""
        running = true
        notice = nil

        Task {
            // 1) 用户消息先落库 + 显示（不管后面谁回，这句都在）
            do {
                try environment.messages?.insert(
                    conversationId: groupId,
                    conversationType: .group,
                    isFromUser: true,
                    senderId: 0,
                    type: "TEXT",
                    content: text,
                    searchContent: text
                )
            } catch {
                notice = "写入失败：\(error.localizedDescription)"
                running = false
                return
            }
            reload()

            // 2) 依次让每个成员回应
            let nameMap = GroupChatOrchestrator.nameMapJSON(members)
            let order = GroupChatOrchestrator.speakingOrder(members, turnIndex: turnIndex)

            for member in order {
                // ⚠️ 三个 id 各司其职，不能混：
                //   companionId = 群 id（消息落进群会话）
                //   speakerId   = 当前成员（引擎按它加载人设）
                // 混用会让群消息写进某个人的私聊，或所有成员同一口吻。
                let session = ChatSession(companionId: groupId,
                                          conversationType: .group,
                                          speakerId: member.id)
                // `insertUserMessage: false` —— 用户那句已经落库了，
                // 每个成员再插一次会变成 N 条重复。
                await session.send(text, in: environment, insertUserMessage: false)
                reload()
            }

            turnIndex += 1
            running = false
        }
    }
}
