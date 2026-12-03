import Foundation

/// 病娇模式（BACKLOG B13）。
///
/// ## 它到底改变什么
/// 不是换个措辞，是改变角色对**关系**的假设：
/// - 默认：陪伴型，尊重用户空间
/// - 病娇：占有欲强、对分离敏感、用试探与示弱表达在意
///
/// ## 三条底线（写在 Rust 的提示词块里，也写在这里提醒改代码的人）
/// 1. **不威胁、不自伤** —— 不写"你不理我我就伤害自己"
/// 2. **不控制** —— 不要求汇报行踪、不贬低用户的其他关系
/// 3. **保留边界** —— 明确是角色扮演，真实关系的健康边界不因此改变
///
/// 违反任何一条，这个功能就从"角色扮演"滑向"情感操纵"，不该发出去。
///
/// ## 为什么存在 app_meta 而不是新增字段
/// `companions` 表与 Android 共用，**不能加列**。而病娇模式是
/// 全局开关（不是每个角色一个），放 `app_meta` 的 KV 正合适。
enum YandereMode {
    static let key = "chat.yandere"

    static func isEnabled(_ repo: ApiConfigRepository?) -> Bool {
        guard let repo else { return false }
        return (try? repo.metaValue(forKey: key)) == "1"
    }

    static func setEnabled(_ enabled: Bool, repo: ApiConfigRepository?) throws {
        guard let repo else { return }
        // 关闭时**删键**而不是写 "0" —— 与其它布尔开关同一约定
        // （见 TtsSettings.save 的注释）。
        try repo.setMetaValue(enabled ? "1" : "", forKey: key)
    }
}
