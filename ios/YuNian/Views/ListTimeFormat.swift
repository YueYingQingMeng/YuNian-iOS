import Foundation

/// 列表行右上角的时间文字（会话列表与群列表共用）。
///
/// 第 281 轮从 `ConversationRow` 里抽出来：群列表行改成与会话列表同一套
/// 两层层级后，两边各写一份格式化，迟早出现"会话列表显示『下午 4:12』、
/// 群列表显示『16:12』"这种同屏不一致。
///
/// 规则保持原样：今天的消息显示时间（`下午 4:12`），
/// 更早的显示日期（`2026/12/3`）—— 相对日期交给 `DateFormatter` 自己判断。
enum ListTimeFormat {

    static func string(milliseconds: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        let isToday = Calendar.current.isDateInToday(date)
        formatter.dateStyle = isToday ? .none : .short
        formatter.timeStyle = isToday ? .short : .none
        return formatter.string(from: date)
    }
}

/// 聊天里的**时间点**标签（时间分隔线、搜索结果行共用）。
///
/// 第 285 轮从 `ChatView` 里抽出来：全局搜索结果行原先用
/// `.formatted(date: .abbreviated, time: .shortened)`，中文下是
/// 「2026年12月12日 14:16」，而聊天页分隔线同一条消息写「12月3日 06:29」——
/// 同一个 App 里两套日期口径，且今年内还带着年份。
///
/// 规则（与系统「信息」一致）：
/// - 今天 → `今天 06:29`
/// - 昨天 → `昨天 06:29`
/// - 今年 → `12月3日 06:29`
/// - 跨年 → `2025年12月3日 06:29`
///
/// 时间一律 **24 小时制**：扫一列时间点时，12/24 小时混排会参差不齐，
/// 而且消息记录是"历史时点"，不该跟系统 12 小时偏好走。
enum MessageTimeFormat {

    static func label(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = timeFormatter.string(from: date)
        if calendar.isDateInToday(date) { return "今天 \(time)" }
        if calendar.isDateInYesterday(date) { return "昨天 \(time)" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let day = sameYear ? monthDayFormatter.string(from: date)
                           : yearMonthDayFormatter.string(from: date)
        return "\(day) \(time)"
    }

    /// 中文下写成「12月3日」「2026年12月3日」—— 用模板而不是写死格式，
    /// 换语言时不会剩下半截中文。
    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f
    }()

    private static let yearMonthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("yMMMd")
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "HH:mm"
        return f
    }()
}
