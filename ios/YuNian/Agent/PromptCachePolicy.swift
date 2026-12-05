import Foundation

/// 提示词缓存策略（第 267 轮）。
///
/// # 它省的是什么钱
///
/// 每一轮请求里最大的一块**稳定前缀**是「工具定义 + 系统提示」（角色设定、
/// 记忆、世界书、运行时指令）。这部分每轮一字不差地重发，供应商按全价计费。
///
/// Anthropic 的**前缀缓存**允许把它缓存住：写入按 1.25 倍计费，读取按 **0.1 倍**。
/// 只要同一会话聊过两轮以上，就是净赚。
///
/// # 为什么只对 Anthropic 给开关
///
/// | 供应商 | 缓存方式 | 我们能控制的 |
/// |---|---|---|
/// | Anthropic | 显式 `cache_control` 断点 | ✅ 打不打标记 |
/// | DeepSeek / Kimi / OpenAI | **服务端自动** | ❌ 没有可下发的字段 |
///
/// 所以这一页只影响 Anthropic 协议（`formatHint == "anthropic"`）的渠道。
/// 其余渠道**本来就在自动缓存**，不需要也不应该塞未知字段 ——
/// 严格校验的网关会因未知字段直接 400，而 4xx 在重试策略里是 fatal。
///
/// # 默认值
///
/// 默认 **5 分钟**（Anthropic 的标准 TTL）。不写 `ttl` 字段能用最老版本的 API，
/// 兼容面最大。1 小时是它的扩展选项，只在你明确选了才下发。
enum PromptCachePolicy: String, CaseIterable, Identifiable {
    /// 不下发 `cache_control` —— 每一轮都按全价重发前缀。
    case off
    /// 5 分钟（Anthropic 默认 TTL，不写 `ttl` 字段）。
    case fiveMinutes = "5m"
    /// 1 小时（扩展 TTL，显式下发 `ttl: "1h"`）。
    case oneHour = "1h"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .fiveMinutes: return "5 分钟"
        case .oneHour: return "1 小时"
        }
    }

    var subtitle: String {
        switch self {
        case .off:
            return "不下发缓存标记，每一轮按全价计费"
        case .fiveMinutes:
            return "标准 TTL，兼容性最好（默认）"
        case .oneHour:
            return "适合长对话；需要较新的 API 版本"
        }
    }

    /// 下发给引擎的字符串。`off` 下发 `"off"`，其余下发 TTL 值。
    ///
    /// 与「回复语言」不同，这里**不搞"缺键 = 某一种"**：
    /// Rust 侧缺键按**关闭**处理（引擎是 iOS / Android 共用的，
    /// Android 不下发这个键，缺键默认开会把它的请求体悄悄改掉）。
    /// 所以 iOS **总是显式下发**，用户选「关闭」也必须显式写 `"off"`。
    var wireValue: String { rawValue }

    // MARK: - 存取

    /// app_meta 键（与 `chat.reply_language` / `feature_route.*` 同级）。
    static let storageKey = "provider.prompt_cache"

    /// 读不到或值不认识时退回 **5 分钟**（默认策略），不是 `.off`。
    ///
    /// 这是 **iOS 侧的默认值**，不是引擎的：Rust 那边缺键 = 关闭
    /// （因为引擎两端共用，Android 不下发这个键）。iOS 在
    /// `AppEnvironment` 里总是把这个值写进 `settings_json`，
    /// 所以 iOS 的用户默认还是 5 分钟。
    ///
    /// 为什么 iOS 默认选 5m 而不是关：误开最多一次 400（看得见、关得掉），
    /// 误关则是用户以为开着、实际白付几个月全价 —— 后者发现不了。
    static func load(from repo: ApiConfigRepository) -> PromptCachePolicy {
        guard let raw = try? repo.metaValue(forKey: storageKey),
              let value = PromptCachePolicy(rawValue: raw) else { return .fiveMinutes }
        return value
    }

    func save(to repo: ApiConfigRepository) throws {
        try repo.setMetaValue(rawValue, forKey: Self.storageKey)
    }
}
