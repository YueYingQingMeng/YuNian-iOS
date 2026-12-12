import XCTest

/// 角色主动留言 · 打开补发（第 277 轮）。
///
/// ## 这套测试挡住的四类错
///
/// 1. **说谎**：没到点/未启用/上次已补过还补发。
/// 2. **重复补发**：lastFired 判定写错，同一条计划每次打开都补一句。
/// 3. **越界时刻**：25 点/-1 分被 DateComponents 静默忽略 → 永远不触发。
/// 4. **补发标注不诚实**：标注要写明"原本想说的时刻"和"打开时补上"，
///    触发文本要告诉模型用自己的口吻、不要解释补发。
@testable import YuNian
final class ProactiveAutomationTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!  // 固定北京时间，避免测试机时区影响
        return cal
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = calendar
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d
        comps.hour = h; comps.minute = min; comps.second = 0
        return c.date(from: comps)!
    }

    // MARK: - 该不该补发（防"说谎"与重复）

    func testDisabledRuleNeverFires() {
        var rule = ProactiveAutomation.Rule(companionId: 1, enabled: false, hour: 9)
        let now = date(2026, 12, 11, 12, 0)
        let d = ProactiveAutomation.isDue(rule: rule, now: now, calendar: calendar)
        XCTAssertFalse(d.due)
        rule.enabled = true
        XCTAssertTrue(ProactiveAutomation.isDue(rule: rule, now: now, calendar: calendar).due)
    }

    func testBeforeScheduledTimeTodayFiresYesterday() {
        // 早上 8 点打开，规则是每天 9 点 → 补的是"昨天 9 点"那句，不是未来。
        let rule = ProactiveAutomation.Rule(companionId: 1, enabled: true, hour: 9)
        let now = date(2026, 12, 11, 8, 0)
        let d = ProactiveAutomation.isDue(rule: rule, now: now, calendar: calendar)
        XCTAssertTrue(d.due)
        let cal = calendar
        XCTAssertEqual(cal.component(.day, from: d.scheduledAt!), 10, "应补昨天那次")
    }

    func testAfterScheduledTimeFiresToday() {
        let rule = ProactiveAutomation.Rule(companionId: 1, enabled: true, hour: 9)
        let now = date(2026, 12, 11, 12, 0)
        let d = ProactiveAutomation.isDue(rule: rule, now: now, calendar: calendar)
        XCTAssertTrue(d.due)
        XCTAssertEqual(calendar.component(.day, from: d.scheduledAt!), 11)
        XCTAssertEqual(calendar.component(.hour, from: d.scheduledAt!), 9)
    }

    func testAlreadyFiredDoesNotRepeat() {
        let rule = ProactiveAutomation.Rule(companionId: 1, enabled: true, hour: 9)
        let now = date(2026, 12, 11, 12, 0)
        let scheduled = ProactiveAutomation.nextOccurrence(of: rule, before: now, calendar: calendar)!
        let fired = Int64(scheduled.timeIntervalSince1970 * 1000)
        var done = rule
        done.lastFiredAtMs = fired
        XCTAssertFalse(ProactiveAutomation.isDue(rule: done, now: now, calendar: calendar).due,
                       "这一条已经补过，不能再补第二次")
    }

    func testTooLongTopicRejected() {
        var rule = ProactiveAutomation.Rule(companionId: 1, enabled: true, hour: 9)
        let now = date(2026, 12, 11, 12, 0)
        rule.topic = String(repeating: "话", count: 201)
        XCTAssertFalse(ProactiveAutomation.isDue(rule: rule, now: now, calendar: calendar).due)
        rule.topic = String(repeating: "话", count: 200)
        XCTAssertTrue(ProactiveAutomation.isDue(rule: rule, now: now, calendar: calendar).due)
    }

    // MARK: - 时间夹取（防静默不触发）

    func testNormalizedTimeClamps() {
        XCTAssertEqual(ProactiveAutomation.normalizedTime(hour: 25, minute: 70).hour, 23)
        XCTAssertEqual(ProactiveAutomation.normalizedTime(hour: 25, minute: 70).minute, 59)
        XCTAssertEqual(ProactiveAutomation.normalizedTime(hour: -1, minute: -5).hour, 0)
        XCTAssertEqual(ProactiveAutomation.normalizedTime(hour: -1, minute: -5).minute, 0)
        XCTAssertEqual(ProactiveAutomation.normalizedTime(hour: 9, minute: 30).hour, 9)
    }

    // MARK: - 文案诚实

    func testTriggerTextTellsModelToSpeakNaturally() {
        let scheduled = date(2026, 12, 11, 9, 0)
        let now = date(2026, 12, 11, 12, 0)
        let text = ProactiveAutomation.triggerText(topic: "聊聊今天", scheduledAt: scheduled, now: now)
        XCTAssertTrue(text.contains("自己的口吻"))
        XCTAssertTrue(text.contains("不要解释"))
        XCTAssertTrue(text.contains("聊聊今天"))
    }

    func testEmptyTopicStillTriggers() {
        let scheduled = date(2026, 12, 11, 9, 0)
        let now = date(2026, 12, 11, 12, 0)
        let text = ProactiveAutomation.triggerText(topic: "   ", scheduledAt: scheduled, now: now)
        XCTAssertFalse(text.contains("话题："), "空白话题不该出现在触发文本里")
        XCTAssertTrue(text.contains("主动说的一句话"))
    }

    func testMakeupLabelStatesScheduledTimeAndCatchUp() {
        let scheduled = date(2026, 12, 11, 9, 0)
        let now = date(2026, 12, 11, 12, 0)
        let label = ProactiveAutomation.makeupLabel(scheduledAt: scheduled, now: now, calendar: calendar)
        XCTAssertTrue(label.contains("今天"), "同一天应说「今天」而不是完整日期")
        XCTAssertTrue(label.contains("9:00"), "要写明原本想说的时刻")
        XCTAssertTrue(label.contains("打开时补上"), "必须诚实说明是补发的")
    }

    func testMakeupLabelUsesDateForOtherDay() {
        let scheduled = date(2026, 12, 10, 9, 0)
        let now = date(2026, 12, 11, 12, 0)
        let label = ProactiveAutomation.makeupLabel(scheduledAt: scheduled, now: now, calendar: calendar)
        XCTAssertFalse(label.contains("今天"))
        XCTAssertTrue(label.contains("打开时补上"))
    }

    /// 设备时区与传入日历不一致时，**以传入日历为准**。
    ///
    /// 这就是 CI 上红、本机绿的那条：用例按北京时间造 `Date`，
    /// 而 CI 的模拟器在 UTC —— 原先 `makeupLabel` 读 `Calendar.current`，
    /// 同一时刻被显示成 01:00（还跨不跨日也跟着变）。标注要么全按设备时区、
    /// 要么全按传入日历，不能一半一半。
    func testMakeupLabelHonorsInjectedCalendarNotDeviceTimeZone() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let scheduled = date(2026, 12, 11, 9, 0)   // 北京时间 09:00 = UTC 01:00
        let now = date(2026, 12, 11, 12, 0)
        let label = ProactiveAutomation.makeupLabel(scheduledAt: scheduled,
                                                   now: now,
                                                   calendar: utc)
        XCTAssertTrue(label.contains("1:00"), "UTC 下应显示 01:00，实际：\(label)")
        XCTAssertFalse(label.contains("9:00"), "不该混用设备时区的时刻，实际：\(label)")
        XCTAssertTrue(label.contains("今天"), "两个时刻在 UTC 下仍是同一天")
    }
}
