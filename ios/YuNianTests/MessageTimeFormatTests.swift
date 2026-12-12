import XCTest
@testable import YuNian

/// 消息时间标签（第 285 轮）：时间分隔线与全局搜索结果行共用一套口径。
///
/// ## 守的是什么
/// 这里错了**不会崩**，只会让用户困惑：
/// - 「今天/昨天」判断错了 → 昨天说的话被当成今天
/// - 今年内还带年份 → 一屏日期比消息还长（284 轮刚修过一轮）
/// - 跟着系统 12 小时偏好走 → 一列时间点参差不齐
///
/// 断言尽量不依赖运行机器语言：中文前缀（今天/昨天）是我们自己拼的，
/// 月份日式样随 `Locale` 变，所以只断言「含不含年份数字」这类结构性事实。
final class MessageTimeFormatTests: XCTestCase {

    private let calendar = Calendar.current

    /// 以「今天 09:05」为锚造一个稳定时间点，避免测试跨午夜时随机失败。
    private func anchoredNoon(daysFromToday offset: Int = 0) -> Date {
        let startOfToday = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: offset, to: startOfToday)!
            .addingTimeInterval(9 * 3600 + 5 * 60)
    }

    func test_today_usesRelativePrefix() {
        let date = anchoredNoon()
        let label = MessageTimeFormat.label(for: date, now: date)
        XCTAssertTrue(label.hasPrefix("今天 "), "今天应当带相对前缀，实际：\(label)")
        XCTAssertTrue(label.hasSuffix("09:05"), "应当以 24 小时制时间收尾，实际：\(label)")
    }

    func test_yesterday_usesRelativePrefix() {
        let now = anchoredNoon()
        let date = anchoredNoon(daysFromToday: -1)
        let label = MessageTimeFormat.label(for: date, now: now)
        XCTAssertTrue(label.hasPrefix("昨天 "), "昨天应当带相对前缀，实际：\(label)")
    }

    /// ⚠️ 第 284 轮的规则：今年内的消息**不该**再写年份。
    func test_sameYear_omitsYear() {
        let now = anchoredNoon()
        let year = calendar.component(.year, from: now)
        // 取今年 3 月 3 日 —— 既不是今天也不是昨天。
        var comps = DateComponents()
        comps.year = year
        comps.month = 3
        comps.day = 3
        comps.hour = 9
        comps.minute = 5
        guard var date = calendar.date(from: comps) else {
            return XCTFail("构造今年 3 月 3 日失败")
        }
        // 今天恰好是 3 月 3 日时，"相对前缀"会盖掉日期部分，这条用例失去意义。
        // 往前挪两天即可（仍是今年，测的仍然是「不含年份」）。
        if calendar.isDateInToday(date) || calendar.isDateInYesterday(date) {
            date = calendar.date(byAdding: .day, value: -2, to: date) ?? date
        }

        let label = MessageTimeFormat.label(for: date, now: now)
        XCTAssertFalse(label.contains(String(year)), "今年内不该出现年份，实际：\(label)")
        XCTAssertFalse(label.hasPrefix("今天 "), "3 月 3 日不该被当成今天，实际：\(label)")
    }

    /// 跨年的消息必须带年份，否则「12月3日」会和今年的同一天混淆。
    func test_previousYear_includesYear() {
        let now = anchoredNoon()
        let lastYear = calendar.component(.year, from: now) - 1
        var comps = DateComponents()
        comps.year = lastYear
        comps.month = 3
        comps.day = 3
        comps.hour = 9
        comps.minute = 5
        guard let date = calendar.date(from: comps) else {
            return XCTFail("构造去年 3 月 3 日失败")
        }

        let label = MessageTimeFormat.label(for: date, now: now)
        XCTAssertTrue(label.contains(String(lastYear)), "跨年必须写年份，实际：\(label)")
    }

    /// 下午 1 点写成 13:05，而不是 01:05 / 1:05 PM —— 列对齐依赖固定宽度。
    func test_afternoon_is24Hour() {
        let now = anchoredNoon()
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = 13
        comps.minute = 5
        guard let date = calendar.date(from: comps) else {
            return XCTFail("构造 13:05 失败")
        }

        let label = MessageTimeFormat.label(for: date, now: now)
        XCTAssertTrue(label.hasSuffix("13:05"), "应当是 24 小时制，实际：\(label)")
        XCTAssertFalse(label.uppercased().contains("PM"), "不该出现 12 小时制标记，实际：\(label)")
    }
}
