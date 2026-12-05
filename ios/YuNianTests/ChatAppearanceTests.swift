import GRDB
import XCTest

/// 聊天外观（第 270 轮）。
///
/// ## 这套测试要挡住的三类错
///
/// 1. **默认值改了别人的观感**：从没调过外观的人，看到的必须与第 260 轮定稿
///    一模一样（圆角 18 / 内边距 1.0 / 宽度 86% / 柔和填充）。默认值漂了，
///    等于替所有老用户做了一次无声的改版。
/// 2. **越界的值没被夹住**：圆角 200 会让气泡变成一个整圆 ——
///    那不是"个性化"，是界面坏了。任何来源（滑杆、手改、旧版本）都要夹。
/// 3. **存进去读不回来**：JSON 键名不一致或枚举值变了，用户调完重进就复原。
@testable import YuNian
final class ChatAppearanceTests: XCTestCase {

    private func makeRepo() throws -> (ApiConfigRepository, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("appearance_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (ApiConfigRepository(database: database), dir)
    }

    // MARK: - 默认值 = 第 260 轮定稿

    /// 关键回归：没调过外观的人看到的必须和以前一样。
    func testDefaultMatchesRound260Values() {
        let appearance = ChatAppearance.default
        XCTAssertEqual(appearance.cornerRadius, 18, "圆角默认必须等于 YNTheme.Radius.bubble")
        XCTAssertEqual(appearance.paddingScale, 1.0, "内边距倍率默认必须是 1.0（14×10）")
        XCTAssertEqual(appearance.width, .wide)
        XCTAssertEqual(appearance.width.fraction, 0.86)
        XCTAssertEqual(appearance.lift, 0.5)
        XCTAssertEqual(appearance.material, .soft)
        XCTAssertEqual(appearance.material.assistantOpacity, 1.0)
    }

    /// 从没存过 → 默认。
    func testLoadWithoutStoredValueReturnsDefault() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(ChatAppearance.load(from: repo), .default)
    }

    // MARK: - 夹范围

    /// 越界值必须被夹住 —— 这是"界面没坏"的最后一道防线。
    func testClampBoundsEverything() {
        var appearance = ChatAppearance()
        appearance.cornerRadius = 200
        appearance.paddingScale = 9
        appearance.lift = -3

        let clamped = appearance.clamped()
        XCTAssertEqual(clamped.cornerRadius, ChatAppearance.cornerRange.upperBound)
        XCTAssertEqual(clamped.paddingScale, ChatAppearance.paddingRange.upperBound)
        XCTAssertEqual(clamped.lift, ChatAppearance.liftRange.lowerBound)
    }

    func testClampKeepsValuesInRangeUntouched() {
        var appearance = ChatAppearance()
        appearance.cornerRadius = 12
        appearance.paddingScale = 1.2
        appearance.lift = 0.3
        XCTAssertEqual(appearance.clamped(), appearance)
    }

    // MARK: - 往返

    func testRoundTrip() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        var appearance = ChatAppearance()
        appearance.material = .glass
        appearance.cornerRadius = 24
        appearance.paddingScale = 1.3
        appearance.width = .short
        appearance.lift = 1.0

        try appearance.save(to: repo)
        XCTAssertEqual(ChatAppearance.load(from: repo), appearance)
    }

    /// 坏 JSON（手改过、版本回退）→ 退回默认，不崩也不给半套值。
    func testCorruptJSONFallsBackToDefault() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        try repo.setMetaValue("这不是 JSON", forKey: ChatAppearance.storageKey)
        XCTAssertEqual(ChatAppearance.load(from: repo), .default)
    }

    /// 枚举值不认识（例如将来加了新材质又退回旧版本）→ 退回默认。
    func testUnknownEnumValueFallsBackToDefault() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        try repo.setMetaValue(#"{"material":"未来的材质","cornerRadius":18,"paddingScale":1,"width":"wide","lift":0.5}"#,
                              forKey: ChatAppearance.storageKey)
        XCTAssertEqual(ChatAppearance.load(from: repo), .default)
    }

    /// 存进去的值即使越界，读出来也是夹好的 —— 防止旧版本存了 200 的圆角。
    func testLoadClampsStoredValues() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        try repo.setMetaValue(#"{"material":"soft","cornerRadius":200,"paddingScale":1,"width":"wide","lift":0.5}"#,
                              forKey: ChatAppearance.storageKey)
        XCTAssertEqual(ChatAppearance.load(from: repo).cornerRadius,
                       ChatAppearance.cornerRange.upperBound)
    }

    // MARK: - 复位

    func testResetRestoresDefault() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        var appearance = ChatAppearance()
        appearance.cornerRadius = 8
        try appearance.save(to: repo)

        try ChatAppearance.reset(in: repo)
        XCTAssertEqual(ChatAppearance.load(from: repo), .default)
    }

    // MARK: - 档位取值

    /// 宽度三档必须**递增**且都在合理范围 —— 短句比长句还宽就说不通了。
    func testWidthFractionsAreOrdered() {
        let fractions = ChatAppearance.Width.allCases.map(\.fraction)
        XCTAssertEqual(fractions, fractions.sorted(), "宽度档位必须递增")
        XCTAssertEqual(Set(fractions).count, fractions.count, "三档不能有重复值")
        XCTAssertTrue(fractions.allSatisfy { $0 > 0.5 && $0 <= 1.0 })
    }

    /// 材质三档的不透明度必须**递减**（柔和最实、轻玻璃最淡），
    /// 且用户气泡恒为 1.0（品牌色淡下去就不像"我说的"）。
    func testMaterialOpacitiesAreOrdered() {
        XCTAssertEqual(ChatAppearance.Material.soft.assistantOpacity, 1.0)
        XCTAssertGreaterThan(ChatAppearance.Material.soft.assistantOpacity,
                             ChatAppearance.Material.frosted.assistantOpacity)
        XCTAssertGreaterThan(ChatAppearance.Material.frosted.assistantOpacity,
                             ChatAppearance.Material.glass.assistantOpacity)
    }
}
