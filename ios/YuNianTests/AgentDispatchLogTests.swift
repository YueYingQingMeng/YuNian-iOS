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
}
