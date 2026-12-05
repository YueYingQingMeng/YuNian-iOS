import XCTest
import GRDB
@testable import YuNian

/// 回合调度日志（BACKLOG E4）：`agent_dispatch_log` 的写入与序列化。
///
/// ## 守的是什么
/// 这张表是「AI 是怎么跑的」的唯一证据面。它写错**不会报错**：
/// - JSON 键名与 Android 不一致 → 诊断脚本解析出空数组
/// - querySummary 按字节截断 → 中文变乱码
/// - 表名/列名拼错 → 只在运行时插入失败
///
/// 所以纯函数与「真写入并回读」都要测。
final class AgentDispatchLogTests: XCTestCase {

    // MARK: - 工具调用明细

    func test_encodeToolCalls_emptyIsBracketPair() {
        XCTAssertEqual(AgentDispatchLogStore.encodeToolCalls([]), "[]")
    }

    func test_encodeToolCalls_usesAndroidKeys() throws {
        let calls = [
            AgentToolCallRecord(name: "emit_bubble", args: #"{"text":"你好"}"#,
                                result: #"{"ok":true}"#, elapsedMs: 12, ok: true),
            AgentToolCallRecord(name: "send_sticker", args: "{}",
                                result: #"{"ok":false,"error":"未找到表情"}"#, elapsedMs: 3, ok: false),
        ]
        let json = AgentDispatchLogStore.encodeToolCalls(calls)
        let data = try XCTUnwrap(json.data(using: .utf8))
        let parsed = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        )
        XCTAssertEqual(parsed.count, 2)
        // 键名是跨端契约：name / args / result / elapsedMs / ok
        XCTAssertEqual(Set(parsed[0].keys),
                       ["name", "args", "result", "elapsedMs", "ok"])
        XCTAssertEqual(parsed[0]["name"] as? String, "emit_bubble")
        XCTAssertEqual(parsed[1]["ok"] as? Bool, false)
        XCTAssertEqual(parsed[1]["elapsedMs"] as? Int, 3)
    }

    // MARK: - 事件流

    func test_encodeEvents_emptyIsBracketPair() {
        XCTAssertEqual(AgentDispatchLogStore.encodeEvents([]), "[]")
    }

    func test_encodeEvents_onlyThreeKeys() throws {
        let events = [
            AgentEvent(kind: "bubble", text: "第一段", extra: ""),
            AgentEvent(kind: "sticker", text: "", extra: "开心"),
        ]
        let json = AgentDispatchLogStore.encodeEvents(events)
        let data = try XCTUnwrap(json.data(using: .utf8))
        let parsed = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [[String: String]]
        )
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(Set(parsed[0].keys), ["kind", "text", "extra"])
        XCTAssertEqual(parsed[0]["kind"], "bubble")
        XCTAssertEqual(parsed[1]["extra"], "开心")
    }

    // MARK: - 摘要

    func test_summarize_shortQueryUnchanged() {
        XCTAssertEqual(AgentDispatchLogStore.summarize("  今天好累  "), "今天好累")
    }

    func test_summarize_truncatesAt200Characters() {
        let long = String(repeating: "念", count: 250)
        let summary = AgentDispatchLogStore.summarize(long)
        XCTAssertEqual(summary.count, 200, "按字符截断，不是按字节")
        XCTAssertTrue(summary.allSatisfy { $0 == "念" }, "不能把一个字切成半个")
    }

    // MARK: - 真写入并回读

    func test_record_writesRowWithExpectedColumns() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dispatch_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let database = try YuNianDatabase(
            databaseURL: tmpDir.appendingPathComponent("yunian_database")
        )
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        let completed = started.addingTimeInterval(2.5)

        AgentDispatchLogStore.record(
            companionId: 7,
            sessionId: "7",
            dispatchId: "turn-abc",
            provider: "OPENAI",
            model: "gpt-4o-mini",
            startedAt: started,
            completedAt: completed,
            roundsUsed: 2,
            finishedReason: "completed",
            error: nil,
            toolNames: ["emit_bubble", "send_sticker"],
            toolCalls: [
                AgentToolCallRecord(name: "emit_bubble", args: "{}",
                                    result: #"{"ok":true}"#, elapsedMs: 5, ok: true),
            ],
            events: [AgentEvent(kind: "bubble", text: "你好", extra: "")],
            querySummary: "在吗",
            database: database
        )

        let row = try database.pool.read { db in
            try Row.fetchOne(db, sql: """
                SELECT companionId, sessionId, dispatchId, provider, model,
                       startedAtMs, completedAtMs, roundsUsed, finishedReason,
                       error, toolNames, toolCallsJson, eventsJson, querySummary
                FROM agent_dispatch_log WHERE dispatchId = ?
                """, arguments: ["turn-abc"])
        }
        let unwrapped = try XCTUnwrap(row)
        XCTAssertEqual(unwrapped["companionId"] as Int64?, 7)
        XCTAssertEqual(unwrapped["sessionId"] as String?, "7")
        XCTAssertEqual(unwrapped["provider"] as String?, "OPENAI")
        XCTAssertEqual(unwrapped["model"] as String?, "gpt-4o-mini")
        XCTAssertEqual(unwrapped["startedAtMs"] as Int64?,
                       Int64(started.timeIntervalSince1970 * 1000))
        XCTAssertEqual(unwrapped["completedAtMs"] as Int64?,
                       Int64(completed.timeIntervalSince1970 * 1000))
        XCTAssertEqual(unwrapped["roundsUsed"] as Int?, 2)
        XCTAssertEqual(unwrapped["finishedReason"] as String?, "completed")
        XCTAssertEqual(unwrapped["error"] as String?, "")
        XCTAssertEqual(unwrapped["toolNames"] as String?, "emit_bubble,send_sticker")
        XCTAssertTrue((unwrapped["toolCallsJson"] as String? ?? "").contains("emit_bubble"))
        XCTAssertTrue((unwrapped["eventsJson"] as String? ?? "").contains("bubble"))
        XCTAssertEqual(unwrapped["querySummary"] as String?, "在吗")
    }

    func test_record_confirmPendingReasonStoredVerbatim() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dispatch2_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let database = try YuNianDatabase(
            databaseURL: tmpDir.appendingPathComponent("yunian_database")
        )
        AgentDispatchLogStore.record(
            companionId: 1, sessionId: "1", dispatchId: "d1",
            provider: "", model: "",
            startedAt: Date(), completedAt: Date(),
            roundsUsed: 0, finishedReason: "confirm_pending",
            error: nil, toolNames: [], toolCalls: [], events: [],
            querySummary: "", database: database
        )
        let reason = try database.pool.read { db in
            try String.fetchOne(db, sql:
                "SELECT finishedReason FROM agent_dispatch_log WHERE dispatchId = 'd1'")
        }
        XCTAssertEqual(reason, "confirm_pending")
    }

    // MARK: - 每轮的「谁答的」（第 269 轮）

    private func makeDatabase() throws -> (YuNianDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dispatch_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database")), dir)
    }

    @discardableResult
    private func insertTurn(_ database: YuNianDatabase,
                            companionId: Int64?,
                            dispatchId: String,
                            provider: String,
                            model: String,
                            rounds: Int) throws -> Int64 {
        try database.pool.write { db in
            try db.execute(sql: """
            INSERT INTO agent_dispatch_log
              (timestamp, companionId, groupId, sessionId, dispatchId, provider, model,
               startedAtMs, completedAtMs, roundsUsed, finishedReason, error,
               toolNames, toolCallsJson, eventsJson, querySummary)
            VALUES (?,?,NULL,?,?,?,?,0,0,?,'stop','', '','[]','[]','')
            """, arguments: [0, companionId, String(companionId ?? 0), dispatchId,
                             provider, model, rounds])
            return db.lastInsertedRowID
        }
    }

    func test_turnMeta_emptyWhenNoRows() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertTrue(AgentDispatchLogStore.turnMeta(companionId: 1, database: database).isEmpty)
    }

    /// 有模型名就只用模型名 —— 显示「OPENAI · gpt-4o」这种重复前缀是噪音。
    func test_turnMeta_prefersModelOverProvider() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertTurn(database, companionId: 1, dispatchId: "turn-1",
                       provider: "OPENAI", model: "gpt-4o", rounds: 1)

        XCTAssertEqual(AgentDispatchLogStore.turnMeta(companionId: 1, database: database),
                       ["turn-1": "gpt-4o"])
    }

    /// 模型名为空时退回 provider（不能显示空串，那会是一行什么都没有）。
    func test_turnMeta_fallsBackToProvider() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertTurn(database, companionId: 1, dispatchId: "turn-1",
                       provider: "DEEPSEEK", model: "", rounds: 1)

        XCTAssertEqual(AgentDispatchLogStore.turnMeta(companionId: 1, database: database),
                       ["turn-1": "DEEPSEEK"])
    }

    /// 只有**多轮**才写轮数。写「1 轮」是噪音 —— 绝大多数回合都是一轮。
    func test_turnMeta_appendsRoundsOnlyWhenMoreThanOne() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertTurn(database, companionId: 1, dispatchId: "one",
                       provider: "OPENAI", model: "gpt-4o", rounds: 1)
        try insertTurn(database, companionId: 1, dispatchId: "three",
                       provider: "OPENAI", model: "gpt-4o", rounds: 3)

        let meta = AgentDispatchLogStore.turnMeta(companionId: 1, database: database)
        XCTAssertEqual(meta["one"], "gpt-4o")
        XCTAssertEqual(meta["three"], "gpt-4o · 3 轮")
    }

    /// `dispatchId` 为空的行要跳过 —— 挂到空 key 上没有任何消息能对上。
    ///
    /// ⚠️ 键必须是 `dispatchId` 而不是 `sessionId`：后者存的是 companionId
    /// （`ChatSession` 调用时 `dispatchId: turnId`，`sessionId: String(companionId)`）。
    /// 用错列是**静默失效**——界面只是不显示那一行，不会报错。
    func test_turnMeta_skipsRowsWithoutDispatchId() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertTurn(database, companionId: 1, dispatchId: "",
                       provider: "OPENAI", model: "gpt-4o", rounds: 1)

        XCTAssertTrue(AgentDispatchLogStore.turnMeta(companionId: 1, database: database).isEmpty)
    }

    /// 只看本角色 —— 别的角色的回合不能串进来。
    func test_turnMeta_isScopedToCompanion() throws {
        let (database, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }

        try insertTurn(database, companionId: 1, dispatchId: "mine",
                       provider: "OPENAI", model: "gpt-4o", rounds: 1)
        try insertTurn(database, companionId: 2, dispatchId: "other",
                       provider: "OPENAI", model: "gpt-4o", rounds: 1)

        let meta = AgentDispatchLogStore.turnMeta(companionId: 1, database: database)
        XCTAssertEqual(Set(meta.keys), ["mine"])
    }

    /// 数据库为 nil 时返回空表而不是崩 —— 启动早期/测试环境会走到。
    func test_turnMeta_nilDatabaseIsEmpty() {
        XCTAssertTrue(AgentDispatchLogStore.turnMeta(companionId: 1, database: nil).isEmpty)
    }
}
