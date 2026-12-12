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
