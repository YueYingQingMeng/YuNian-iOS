import SwiftUI

/// 群聊页（第 276 轮；第 278 轮补设置入口与发言人头像）。
///
/// # 为什么不复用 `ChatView`
///
/// `ChatViewContent` 有 1600 行，深度绑定「一个角色 + 一个 `ChatViewModel`」：
/// 输入栏、工具确认、账本、多选、表情、语音播放全在里面。
/// 把它改成"单聊/群聊通用容器"会牵动每一个分支 —— 而群聊只需要
/// **发消息 + 看发言 + 区分说话人 + 管理成员**。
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
///
/// # 成员管理在哪
///
/// 不在这一页编辑 —— 低频破坏性操作（改名/增删人/解散）全在
/// `GroupSettingsView`，这页只留一个入口。聊天是高频页，
/// 手边挂着可编辑表单只会多出误触。
struct GroupChatView: View {

    let groupId: Int64

    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var groupName = ""
    @State private var members: [GroupChatOrchestrator.Member] = []
    /// 全部角色，用来查历史消息的发言人名与头像。
    ///
    /// 只查当前成员是不够的：**被移出群的人，他之前说的话还在历史里**。
    /// 只看成员表的话那些气泡会集体退回「成员」，看着像数据丢了。
    @State private var allCompanions: [CompanionRepository.Companion] = []
    /// 群已经不存在了（被解散 / 备份覆盖）。这时不能再让用户发消息 ——
    /// 发出去的消息没有任何群能认领，会变成删不掉的孤儿。
    @State private var groupMissing = false
    @State private var showSettings = false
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
            if groupMissing {
                missingGroupBar(c)
            } else {
                composer(c)
            }
        }
        .background(YNCanvas())
        .navigationTitle(groupName.isEmpty ? "群聊" : groupName)
        .navigationBarTitleDisplayMode(.inline)
        .tint(c.accent)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "person.3")
                }
                .disabled(groupMissing)
                .accessibilityLabel("群设置")
            }
        }
        .navigationDestination(isPresented: $showSettings) {
            GroupSettingsView(groupId: groupId,
                              onChange: reload,
                              onDissolved: leaveDissolvedGroup)
                .environmentObject(environment)
        }
        .onAppear(perform: reload)
    }

    /// 群被解散后：退回到群列表。
    ///
    /// 不能让用户留在一个已经没了的群上 —— 输入框还在，
    /// 打一句话发出去就是孤儿消息（`messages` 对 `chat_groups` 没有外键）。
    private func leaveDissolvedGroup() {
        showSettings = false
        dismiss()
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

    /// 一条群消息。**必须能一眼看出是谁说的** —— 群里只有气泡分不清人。
    ///
    /// 第 278 轮加了头像：原先只有一行小灰字名字，两三个角色连起来说话时
    /// 眼睛要一行行读名字才追得上谁在说。头像在左侧形成一条竖列，
    /// 连续同一个人发言时视觉上自然连成一段。
    private func messageRow(_ row: MessageRepository.HistoryRow,
                            _ c: YNTheme.Palette) -> some View {
        let isUser = row.isFromUser
        return HStack(alignment: .top, spacing: 8) {
            if isUser {
                Spacer(minLength: 44)
                bubble(row, isUser: true, c: c)
            } else {
                // 头像顶部对齐名字行（+2 让圆心落在名字中间而不是基线）。
                CompanionAvatar(avatarURL: senderCompanion(row.senderId)?.avatarUrl,
                                // 角色已被删掉时空白比假首字好：
                                // 传「成员」会让头像里出现一个"成"，看着像真有这人。
                                name: senderCompanion(row.senderId)?.name ?? "",
                                size: 28)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name(for: row))
                        .font(.caption2)
                        .foregroundStyle(c.textTertiary)
                    bubble(row, isUser: false, c: c)
                }
                Spacer(minLength: 44)
            }
        }
        .padding(.horizontal, 16)
    }

    private func bubble(_ row: MessageRepository.HistoryRow,
                        isUser: Bool,
                        c: YNTheme.Palette) -> some View {
        Text(row.content)
            .font(.body)
            .foregroundStyle(isUser ? c.onAccent : c.textPrimary)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(isUser ? c.accent : c.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: UIScreen.main.bounds.width * 0.72,
                   alignment: isUser ? .trailing : .leading)
    }

    /// 从**全部角色**里找发言人，不只当前成员。
    ///
    /// 被移出群的成员，他之前的发言还在历史里 —— 只查成员表的话
    /// 那些气泡会集体退回「成员」，看起来像数据丢了。
    private func senderCompanion(_ id: Int64) -> CompanionRepository.Companion? {
        guard id != 0 else { return nil }
        return allCompanions.first { $0.id == id }
    }

    /// 群消息的发言者名字。
    ///
    /// `senderId` 由 `ChatSession` 在落库时写入（发言成员 id）。
    /// 老数据 / 备份恢复来的行可能是 0，角色也可能已经被删 ——
    /// 那种情况退回「成员」而不是瞎猜一个，也不能显示空白
    /// （一条没有名字的气泡比"成员"更让人困惑）。
    private func name(for row: MessageRepository.HistoryRow) -> String {
        senderCompanion(row.senderId)?.name ?? "成员"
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
        !running && !groupMissing
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 群没了才用的底栏。**必须给出口**：这一页这时唯一能做的是回去。
    private func missingGroupBar(_ c: YNTheme.Palette) -> some View {
        VStack(spacing: 8) {
            Divider().opacity(0.4)
            Text("这个群已经不在了（可能被解散，或备份覆盖了数据库）。")
                .font(.footnote)
                .foregroundStyle(c.textSecondary)
                .multilineTextAlignment(.center)
            Button("返回群聊列表") { dismiss() }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(c.accent)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    // MARK: - 数据

    private func reload() {
        guard let database = environment.database else { return }
        let repository = ConversationRepository(database: database)

        // 群名与成员。
        //
        // `groupMissing` 只在这里判定：群 id 读不到就是它真的不在了。
        // 之前读失败什么都不改，界面会停在一个"看起来还活着"的旧状态上。
        if let groups = try? repository.groupRows(),
           let group = groups.first(where: { $0.groupId == groupId }) {
            groupName = group.name
            groupMissing = false
        } else {
            groupMissing = true
        }

        allCompanions = (try? environment.companions?.fetchAll()) ?? []
        let ids = (try? repository.groupMemberIds(groupId: groupId)) ?? []
        // 名册统一由 `GroupMembership` 翻 —— 找不到的角色会被丢掉，
        // 名字列表与发言顺序才不会出现"无名氏"。
        members = GroupMembership.members(from: ids, companions: allCompanions)

        history = (try? environment.messages?.history(
            conversationId: groupId, type: .group, limit: 200
        )) ?? []
    }

    // MARK: - 发送与轮转

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // 成员不足就别发：`speakingOrder` 拿 0 个人会连一轮回应都没有，
        // 用户看到"发出去了但没人理"，以为群坏了。这条底线与
        // `GroupMembership` 共用同一个数字。
        guard !text.isEmpty, !running, !groupMissing,
              members.count >= GroupMembership.minimum,
              environment.database != nil else { return }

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
            //
            // 这里**不再**手算 `nameMapJSON` 往下传：名册改由
            // `ChatSession` 在装配请求时自己按 `conversationType == .group`
            // 查库现编（见 `groupNameMapJson`）。在这儿算一份传下去的话，
            // 加人/移人之后它就成了旧名单，而页面不会报错、只会越聊越偏。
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
