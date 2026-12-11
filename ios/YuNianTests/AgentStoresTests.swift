import XCTest
// ⚠️ 第 94 轮：`rows(sql:arguments:)` 用了 GRDB 的 StatementArguments，
// 而本文件只 import XCTest —— CI 报 "cannot find type 'StatementArguments' in scope"。
// `@testable import YuNian` 不会把 GRDB 的类型转出来。
import GRDB
@testable import YuNian

/// `AgentStores` 的 JSON 契约测试。
///
/// ## 为什么重要且此前缺失
/// 这些方法是 Rust 通过 foreign trait 回调的**唯一数据来源**：
/// 键名写错 → Rust 取不到 → 静默失效。而我此前只从 Rust 源码**逐键核对过**
/// （`verify_swift_conformance.py`），从没有在运行时验证过映射结果。
///
/// ## 为什么可测
/// `AgentStores` 的方法是普通 Swift 方法，**不需要 Rust 引擎** ——
/// 直接建库、插行、调用、断言 JSON 即可。
final class AgentStoresTests: XCTestCase {

    private var database: YuNianDatabase!
    private var stores: AgentStores!
    private var dir: URL!

    override func setUpWithError() throws {
        try super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-stores-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        stores = AgentStores(database: database)
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
        database = nil
        stores = nil
        try super.tearDownWithError()
    }

    // MARK: - listMemories

    /// Rust `MemoryMeta` 期望的 snake_case 键集合（agent.rs 的 serde 字段）。
    func testListMemoriesProducesRustContractKeys() throws {
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "一条记忆")

        let json = try objectList(stores.listMemories(scopeJson: #"{"scope":null}"#))
        XCTAssertEqual(json.count, 1, "应返回 1 条（scope 为 null = 全部）")

        let item = try XCTUnwrap(json.first)
        XCTAssertEqual(
            Set(item.keys),
            ["id", "content", "memory_type", "scope", "source_id", "importance",
             "confidence", "access_count", "observed_at", "last_accessed_at",
             "expires_at", "tags"],
            "键集合必须与 Rust 的 MemoryMeta 一致"
        )
        XCTAssertEqual(item["content"] as? String, "一条记忆")
        XCTAssertEqual(item["memory_type"] as? String, "SEMANTIC")
        XCTAssertEqual(item["scope"] as? String, "COMPANION")
        XCTAssertEqual(item["source_id"] as? Int, 0)
        XCTAssertNotNil(item["expires_at"], "expires_at 必须存在（Android 用 NULL 占位）")
    }

    /// 召回过滤：别的设备 / 软删除 / 已过期都不该出现。
    /// 这三条写错都是静默错误（不报错，只是召回不该召回的记忆）。
    func testListMemoriesFiltersDeviceDeletedAndExpired() throws {
        try insertMemory(deviceId: "other-device", content: "别的设备")
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "软删除", isDeleted: true)
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "已过期",
                         expiresAt: Int64(Date().timeIntervalSince1970 * 1000) - 1000)
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "有效")

        let json = try objectList(stores.listMemories(scopeJson: #"{"scope":null}"#))
        let contents = json.compactMap { $0["content"] as? String }
        XCTAssertEqual(contents, ["有效"], "只应剩下有效记忆，实际：\(contents)")
    }

    /// `expires_at` 无值时为 null（Android 的 `JSONObject.NULL`），不是 0 也不是缺键。
    func testListMemoriesExpiresAtIsNullWhenAbsent() throws {
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "无过期")
        let json = try objectList(stores.listMemories(scopeJson: #"{"scope":null}"#))
        let item = try XCTUnwrap(json.first)
        XCTAssertTrue(item.keys.contains("expires_at"), "键必须存在")
        XCTAssertTrue(item["expires_at"] is NSNull, "无值时应为 null，实际 \(String(describing: item["expires_at"]))")
    }

    // MARK: - insertMemory

    /// 空白 content 必须返回 ""（Android `buildCredentialsJson` 式的放弃写入）。
    func testInsertMemoryRejectsBlankContent() {
        XCTAssertEqual(
            stores.insertMemory(metaJson: #"{"content":"   "}"#), "",
            "空白 content 应返回空串且不落库")
        XCTAssertEqual(
            stores.insertMemory(metaJson: #"{"content":""}"#), "",
            "空 content 应返回空串")
    }

    /// session / client_id 要么都写要么都不写 —— 复刻 Android 的 buildCredentialsJson。
    func testCredentialsSessionAndClientIdAreAllOrNothing() throws {
        // 通过 fromKeychain(isPartner:) 的等价逻辑：这里直接验 JSON 形态
        let onlySession = try object(AgentCredentials(session: "s").jsonString())
        XCTAssertNil(onlySession["session"])
        XCTAssertNil(onlySession["client_id"])

        let both = try object(AgentCredentials(session: "s", clientId: "c").jsonString())
        XCTAssertEqual(both["session"] as? String, "s")
        XCTAssertEqual(both["client_id"] as? String, "c")
    }

    /// `source` 由 scope 决定：GROUP → GROUP_CHAT，其它 → CHAT。
    func testInsertMemorySourceDerivesFromScope() throws {
        _ = stores.insertMemory(metaJson: """
            {"content":"群记忆","scope":"GROUP"}
            """)
        let rows = try rows(sql: "SELECT source FROM unified_memories")
        XCTAssertEqual(rows.compactMap { $0["source"] as? String }, ["GROUP_CHAT"],
                       "GROUP scope 应对应 GROUP_CHAT")
    }

    // MARK: - 群聊记忆与单聊记忆的隔离（第 279 轮）

    /// 群聊记忆和单聊记忆**按 `scope` + `source_id` 隔开**。
    ///
    /// 第 279 轮之前群聊请求的 `group_id` 写死成 `nil`，引擎按 `COMPANION`
    /// 召回与写入 —— 群里说的私房话会被记进发言角色的单聊记忆。
    /// 现在请求带上了群 id，这一层就必须真的按 `source_id` 过滤：
    /// 只过滤 `scope` 的话，**所有群**的记忆会混在一起，那种"接上了"等于没接。
    func testGroupAndCompanionMemoriesDoNotMix() throws {
        let groupId: Int64 = 42
        let speakerId: Int64 = 7
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "群里说的",
                         scope: "GROUP", sourceId: groupId, source: "GROUP_CHAT")
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "私聊说的",
                         scope: "COMPANION", sourceId: speakerId)

        let group = try objectList(stores.listMemories(
            scopeJson: #"{"scope":"GROUP","source_id":42}"#))
        XCTAssertEqual(group.compactMap { $0["content"] as? String }, ["群里说的"],
                       "群的召回范围里不能出现这个角色的私聊记忆")

        let chat = try objectList(stores.listMemories(
            scopeJson: #"{"scope":"COMPANION","source_id":7}"#))
        XCTAssertEqual(chat.compactMap { $0["content"] as? String }, ["私聊说的"],
                       "单聊的召回范围里不能出现群里的记忆")

        let otherGroup = try objectList(stores.listMemories(
            scopeJson: #"{"scope":"GROUP","source_id":43}"#))
        XCTAssertTrue(otherGroup.isEmpty, "别的群不能看到这个群的记忆")
    }

    /// `source_id` 缺失时按 0 取（与 Android 一致），**不是"不过滤"** ——
    /// 不过滤的话一次召回会把所有群的记忆都捞进来。
    func testGroupScopeWithoutSourceIdDoesNotLeak() throws {
        try insertMemory(deviceId: DeviceIdentity.deviceId, content: "42 群的记忆",
                         scope: "GROUP", sourceId: 42, source: "GROUP_CHAT")

        let leaked = try objectList(stores.listMemories(scopeJson: #"{"scope":"GROUP"}"#))
        XCTAssertTrue(leaked.isEmpty, "没给 source_id 时不能把别的群的记忆当自己的")
    }

    // MARK: - 辅助

    /// 插一条记忆行。`scope` / `sourceId` / `source` 可指定 ——
    /// 第 279 轮起要验"群聊记忆与单聊记忆互不串"，那三者是分隔依据。
    private func insertMemory(
        deviceId: String, content: String, isDeleted: Bool = false, expiresAt: Int64? = nil,
        scope: String = "COMPANION", sourceId: Int64 = 0, source: String = "CHAT"
    ) throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try database.pool.write { db in
            try db.execute(sql: """
                INSERT INTO unified_memories
                  (memoryType, scope, source, content, summary, confidence, importance,
                   sourceId, createdAt, updatedAt, lastAccessedAt, observedAt, expiresAt,
                   temporalAnchor, accessCount, tags, isDeleted, version, deviceId)
                VALUES ('SEMANTIC',?,?,?,'',1.0,0.5,?,?,?,?,?,?,'',1,'',?,1,?)
                """, arguments: [
                    scope, source, content, sourceId,
                    now, now, now, now, expiresAt,
                    isDeleted ? 1 : 0, deviceId,
                ])
        }
    }

    private func rows(sql: String, arguments: StatementArguments = StatementArguments())
        throws -> [[String: Any]]
    {
        try database.pool.read { db in
            try Row.fetchAll(db, sql: sql, arguments: arguments).map { row in
                var out: [String: Any] = [:]
                for name in row.columnNames { out[name] = row[name] }
                return out
            }
        }
    }

/// 把 JSON 字符串解析成字典，供本文件的断言使用。
///
/// ⚠️ 第 93 轮：测试里 5 处调用它，但我从未定义它 ——
/// CI 报 AgentStoresTests.swift:47/74/82/103/107 全部
/// "cannot find 'object' in scope"。与第 87 轮的 encodeJSON 同型：
/// **我引用了自己没写的符号**。
///
/// ⚠️ 同时这是第 92 轮那个错误的第二次：我第一次把它插进了
/// `final class` 的文档注释里，把类声明和它的注释切割开。
/// 现在放在文件末尾。
private func object(_ json: String) throws -> [String: Any] {
    guard let data = json.data(using: .utf8),
          let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw NSError(domain: "AgentStoresTests", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "不是 JSON 对象"])
    }
    return dict
}

/// 把 JSON **数组**字符串解析成 [[String: Any]]。
///
/// ⚠️ 第 95 轮：我第 93 轮只加了 object(_:)（返回单个字典），
/// 但 `listMemories` 返回的是 JSON **数组**。CI 报一片
///   "value of tuple type 'Dictionary<String, Any>.Element' has no member 'keys'"
///   "cannot access element using subscript for tuple type ... use '.' notation"
/// 根因就是 json.first 拿到的是字典的 (key, value) 元组而不是元素。
private func objectList(_ json: String) throws -> [[String: Any]] {
    guard let data = json.data(using: .utf8),
          let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
        throw NSError(domain: "AgentStoresTests", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "不是 JSON 数组: \(json.prefix(80))"])
    }
    return arr
}
}
