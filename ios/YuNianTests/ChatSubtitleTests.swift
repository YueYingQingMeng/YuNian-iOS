import XCTest

/// 聊天标题的「最近活跃」副行（第 275 轮）。
///
/// ## 这套测试要挡住的三类错
///
/// 1. **不换单位**：写死分钟会出现「最近活跃 1440 分前」这种数字，
///    用户得自己算一天是多少分钟。
/// 2. **刚发完就显示「最近活跃 0 分前」**：应当说「刚刚」。
/// 3. **未来时间**（设备时钟被改过）算出负数。这种输入不会报错，
///    只会显示「最近活跃 -5 分前」。
@testable import YuNian
final class ChatSubtitleTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// `secondsAgo` 秒之前的时刻，格式化成副标题。
    private func text(secondsAgo: TimeInterval) -> String {
        let then = now.addingTimeInterval(-secondsAgo)
        return ChatViewModel.lastActiveText(for: Int64(then.timeIntervalSince1970 * 1000),
                                            now: now)
    }

    func testJustNow() {
        XCTAssertEqual(text(secondsAgo: 0), "刚刚")
        XCTAssertEqual(text(secondsAgo: 30), "刚刚")
    }

    func testMinutes() {
        XCTAssertEqual(text(secondsAgo: 60), "最近活跃 1 分前")
        XCTAssertEqual(text(secondsAgo: 59 * 60), "最近活跃 59 分前")
    }

    /// 到小时就该换单位 —— 不换会出现「最近活跃 1440 分前」。
    func testHours() {
        XCTAssertEqual(text(secondsAgo: 60 * 60), "最近活跃 1 小时前")
        XCTAssertEqual(text(secondsAgo: 23 * 3600), "最近活跃 23 小时前")
    }

    func testDays() {
        XCTAssertEqual(text(secondsAgo: 24 * 3600), "最近活跃 1 天前")
        XCTAssertEqual(text(secondsAgo: 29 * 24 * 3600), "最近活跃 29 天前")
    }

    /// 一个月以上不再给具体数字 —— 「最近活跃 412 天前」对用户没有意义。
    func testVeryOld() {
        XCTAssertEqual(text(secondsAgo: 30 * 24 * 3600), "最近活跃很久了")
        XCTAssertEqual(text(secondsAgo: 400 * 24 * 3600), "最近活跃很久了")
    }

    /// 时钟回拨导致时间戳在未来 → 不能出现负数。
    func testFutureTimestampDoesNotProduceNegative() {
        let future = Int64(now.addingTimeInterval(600).timeIntervalSince1970 * 1000)
        let result = ChatViewModel.lastActiveText(for: future, now: now)
        XCTAssertEqual(result, "刚刚", "未来时间应落到「刚刚」，不能显示负数")
        XCTAssertFalse(result.contains("-"))
    }

    /// 每个档位都不能出现「-」或「0 分前」这类明显错误的文案。
    func testNoNegativeOrZeroMinuteCopy() {
        for seconds in stride(from: 0.0, through: 40 * 24 * 3600, by: 3600.0) {
            let result = text(secondsAgo: seconds)
            XCTAssertFalse(result.contains("-"), "\(seconds) 秒时出现负数：\(result)")
            XCTAssertNotEqual(result, "最近活跃 0 分前", "\(seconds) 秒时应说「刚刚」")
        }
    }
}
