import GRDB
import XCTest

/// 病娇模式（第 262 轮，BACKLOG B13）。
///
/// ## 这套测试要挡住的三类错
/// 1. **默认值把行为改了**：关闭时必须**不下发** `yandere` 键 ——
///    与 Android 完全一致（Android 目前不发这个键）。
/// 2. **开关读不回来**：写进去读不到，用户打开后下一轮没生效。
/// 3. **编码不一致**：Rust 侧 `setting_str("yandere")` 只认字符串
///    `"true"` / `"1"`，iOS 下发 Bool 会读不到（JSON 里是 `true` 不是 `"true"`）。
@testable import YuNian
final class YandereModeTests: XCTestCase {

    private func makeRepo() throws -> (ApiConfigRepository, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yandere_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (ApiConfigRepository(database: database), dir)
    }

    // MARK: - 默认：关闭

    func testDefaultIsDisabled() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertFalse(YandereMode.isEnabled(repo),
                       "默认必须是关闭 —— 与 Android 行为一致")
    }

    func testNilRepositoryIsDisabled() {
        XCTAssertFalse(YandereMode.isEnabled(nil))
        XCTAssertNoThrow(try YandereMode.setEnabled(true, repo: nil))
    }

    // MARK: - 开关往返

    func testEnableThenDisableRoundTrip() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        try YandereMode.setEnabled(true, repo: repo)
        XCTAssertTrue(YandereMode.isEnabled(repo))

        try YandereMode.setEnabled(false, repo: repo)
        XCTAssertFalse(YandereMode.isEnabled(repo))
    }

    /// 关闭时**删键**而不是写 "0" —— 与其它布尔开关同一约定。
    func testDisableClearsTheKey() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        try YandereMode.setEnabled(true, repo: repo)
        XCTAssertEqual(try repo.metaValue(forKey: YandereMode.key), "1")

        try YandereMode.setEnabled(false, repo: repo)
        XCTAssertNil(try repo.metaValue(forKey: YandereMode.key),
                     "关闭后键必须被删掉，不是留一个 \"0\"")
    }

    // MARK: - 下发契约

    /// Rust 侧用 `setting_str("yandere")` 读**字符串**。
    /// iOS 必须下发 `"true"`，不能下发 Bool `true` ——
    /// JSON 里 `true` 与 `"true"` 是不同的值，`as_str()` 对前者返回 None。
    func testSettingsSendsStringTrueNotBool() throws {
        let settings = AgentSettings(yandere: "true")
        let json = settings.jsonString()

        XCTAssertTrue(json.contains("\"yandere\":\"true\""),
                      "必须下发字符串 \"true\"，实际：\(json)")
        XCTAssertFalse(json.contains("\"yandere\":true"),
                       "不能下发 JSON 布尔 —— Rust 的 as_str() 读不到")
    }

    /// 关闭时**不下发这个键**（nil 不参与编码）。
    func testSettingsOmitsKeyWhenDisabled() {
        let settings = AgentSettings()
        let json = settings.jsonString()
        XCTAssertFalse(json.contains("yandere"),
                       "关闭时不该出现这个键，实际：\(json)")
    }
}
