import ActivityKit
import WidgetKit
import SwiftUI

/// 「正在生成回复」的 Live Activity 属性。
///
/// ## 为什么是属性而不是状态
/// Live Activity 的 `ActivityAttributes` 是**静态**部分（启动后不变），
/// `ContentState` 是**动态**部分（可以频繁更新）。角色名不会变，
/// 所以放 attributes；生成阶段和已生成字数会变，放 state。
///
/// ## 为什么不用 App Group
/// 数据由 **App 进程**在生成时写入，由 App 调用 `Activity.update(...)`。
/// 灵动岛/锁屏由系统渲染，**不需要 App 与 extension 共享文件容器** ——
/// 这是它与桌面小组件的关键区别（后者要读 App 的数据库，必须 App Group）。
struct ChatGenerationAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// 当前阶段：`typing`（还没收到第一个 token）/ `streaming`（正在出字）
        var phase: Phase
        /// 已生成的字符数 —— 给用户一个"确实在动"的信号。
        var generatedCharacters: Int
        /// 本轮开始时间，用于显示已用时长。
        var startedAt: Date

        enum Phase: String, Codable, Hashable {
            case typing
            case streaming
        }
    }

    /// 角色名（启动后不变）。
    var companionName: String
}
