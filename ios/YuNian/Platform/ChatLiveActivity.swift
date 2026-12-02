import ActivityKit
import Foundation
import os

/// 管理「正在生成回复」的 Live Activity（第 258 轮）。
///
/// ## 职责边界
/// 它**只负责把 App 内的生成状态同步到灵动岛/锁屏**，不参与任何对话逻辑。
/// 调用点在 `ChatViewModel` 的 phase 变化处 —— 那里已经是"生成开始/结束"的
/// 唯一真相，再开一条并行状态只会两处漂移。
///
/// ## 为什么所有操作都吞掉错误
/// Live Activity 是**锦上添花**的能力：
/// - 用户在系统设置里关掉了「实时活动」
/// - 设备不支持（`ActivityAuthorizationInfo().areActivitiesEnabled == false`）
/// - 系统限流
///
/// 以上任何一种都**不该影响聊天本身**。所以这里所有 `try` 都转成日志，
/// 绝不让它向上抛。
///
/// ## 为什么用单例而不是实例
/// 同一时刻只可能有一个生成中的回合（引擎是单订阅约束），
/// 所以活动也只会有一个。用单例避免"哪个 ViewModel 持有它"的问题。
@MainActor
final class ChatLiveActivity {
    static let shared = ChatLiveActivity()

    private let log = Logger(subsystem: "com.yunian.ai", category: "liveactivity")
    private var activity: Activity<ChatGenerationAttributes>?

    /// 最近一次更新的节流时间。
    ///
    /// ⚠️ Live Activity 的更新会被系统限流（频繁 update 会被合并甚至忽略），
    /// 而流式输出每个 token 都可能触发。这里做 0.5s 节流：
    /// 用户看到"字数在涨"就够了，没必要逐字刷。
    private var lastUpdate: Date = .distantPast
    private let updateInterval: TimeInterval = 0.5

    private init() {}

    // MARK: - 生命周期

    /// 生成开始：起一个活动。
    ///
    /// - Parameter companionName: 角色名（显示在灵动岛/锁屏上）
    func start(companionName: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            log.notice("实时活动未启用，跳过（用户可在系统设置关闭）")
            return
        }

        // 已有活动就先结束 —— 正常流程不会发生，但防止异常路径留下孤儿活动。
        if activity != nil {
            log.notice("已有活动，先结束再重建")
            end()
        }

        let attributes = ChatGenerationAttributes(companionName: companionName)
        let state = ChatGenerationAttributes.ContentState(
            phase: .typing,
            generatedCharacters: 0,
            startedAt: Date()
        )
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: nil)
            )
            log.notice("Live Activity 已启动：\(companionName, privacy: .public)")
        } catch {
            // 常见原因：超出系统允许的活动数上限、用户关闭、模拟器限制。
            log.notice("Live Activity 启动失败：\(error.localizedDescription, privacy: .public)")
            activity = nil
        }
    }

    /// 流式更新：阶段与已生成字数。
    ///
    /// 节流：距上次更新不足 `updateInterval` 就直接返回。
    func update(phase: ChatGenerationAttributes.ContentState.Phase, characters: Int) {
        guard let activity else { return }
        let now = Date()
        guard now.timeIntervalSince(lastUpdate) >= updateInterval else { return }
        lastUpdate = now

        let state = ChatGenerationAttributes.ContentState(
            phase: phase,
            generatedCharacters: characters,
            startedAt: activity.content.state.startedAt
        )
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }

    /// 生成结束：结束活动。
    ///
    /// - Parameter immediate: `true` 时立刻从锁屏移除；`false` 让系统保留一小会儿
    ///   （完成态）再消失 —— 用户切回来能看到"刚刚回复完了"。
    func end(immediate: Bool = false) {
        guard let activity else { return }
        self.activity = nil
        lastUpdate = .distantPast
        Task {
            await activity.end(
                nil,
                dismissalPolicy: immediate ? .immediate : .default
            )
        }
    }
}
