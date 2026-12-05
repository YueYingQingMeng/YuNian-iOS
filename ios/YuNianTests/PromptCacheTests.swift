import GRDB
import XCTest

/// 提示词缓存策略（第 267 轮）。
///
/// ## 这套测试要挡住的三类错
///
/// 1. **默认值把行为改了**：缺键必须是 `5m`（开），不是关闭 ——
///    两种失败方向不对称（误开看得见，误关看不见）。
/// 2. **关不掉**：`off` 必须**显式**下发 `"off"`。若像「回复语言」那样
///    用"不下发 = 关闭"，缺键在 Rust 侧又按 5m 处理 —— 用户永远关不掉。
/// 3. **读不回来**：写进去读不到，用户选了下一轮没生效。
@testable import YuNian
final class PromptCacheTests: XCTestCase {

    private func makeRepo() throws -> (ApiConfigRepository, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cache_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (ApiConfigRepository(database: database), dir)
    }

    // MARK: - 默认

    /// 没写过时是 5 分钟（开），**不是**关闭。
    ///
    /// 理由写在 `PromptCachePolicy.load` 的注释里：误开最多一次 400（看得见），
    /// 误关则是用户以为开着、实际白付几个月全价。
    func testDefaultIsFiveMinutes() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertEqual(PromptCachePolicy.load(from: repo), .fiveMinutes)
    }

    /// 存了不认识的值（例如降级回旧版本）也退回 5 分钟，不报错、不猜成关闭。
    func testUnknownValueFallsBackToDefault() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        try repo.setMetaValue("某个未来的档位", forKey: PromptCachePolicy.storageKey)
        XCTAssertEqual(PromptCachePolicy.load(from: repo), .fiveMinutes)
    }

    // MARK: - 往返

    func testRoundTrip() throws {
        let (repo, dir) = try makeRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        for option in PromptCachePolicy.allCases {
            try option.save(to: repo)
            XCTAssertEqual(PromptCachePolicy.load(from: repo), option,
                           "\(option.title) 存进去读不回来")
        }
    }

    // MARK: - 下发的值

    /// `off` 必须显式下发 `"off"`。
    ///
    /// 约定与「回复语言」「病娇模式」一致（缺键 = 关闭），但**理由不同**：
    /// 那两个是因为 Android 不下发、要保持一致；这个是因为引擎两端共用，
    /// 缺键若默认开启会把 Android 的请求体也改掉。
    /// iOS 因此在 `AppEnvironment` 里**总是**把这个值写进 settings_json。
    func testOffIsExplicitlySent() {
        XCTAssertEqual(PromptCachePolicy.off.wireValue, "off")
        XCTAssertFalse(PromptCachePolicy.off.wireValue.isEmpty)
    }

    /// 三个档位的下发值就是 rawValue，Rust 侧按字符串逐字匹配。
    func testWireValuesMatchRustContract() {
        XCTAssertEqual(PromptCachePolicy.fiveMinutes.wireValue, "5m")
        XCTAssertEqual(PromptCachePolicy.oneHour.wireValue, "1h")

        // 这三个值在 Rust `anthropic_cache_control` 里逐字出现 ——
        // 改任何一个都必须同步改 Rust，否则表现为"选了没反应"。
        let rustValues = Set(["off", "5m", "1h"])
        for option in PromptCachePolicy.allCases {
            XCTAssertTrue(rustValues.contains(option.wireValue),
                          "\(option.wireValue) 不在 Rust 认识的集合里")
        }
    }

    // MARK: - settings_json 落位

    /// 引擎读的是 `settings_json.prompt_cache_policy`（snake_case）。
    /// 键名写错不会报错，只会**静默读不到** —— 所以这里逐字断言。
    func testSettingsKeyIsSnakeCase() {
        let settings = AgentSettings.withSystemTimezone()
        XCTAssertNil(settings.promptCachePolicy, "默认不设置（由 Rust 侧兜底成 5m）")

        var withPolicy = settings
        withPolicy.promptCachePolicy = PromptCachePolicy.oneHour.wireValue
        let data = try? JSONEncoder().encode(withPolicy)
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        XCTAssertEqual(json?["prompt_cache_policy"] as? String, "1h",
                       "键名必须是 prompt_cache_policy")
    }
}
