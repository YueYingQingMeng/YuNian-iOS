import Foundation
import GRDB
import os

/// 一次工具调用的明细（与 Android `AgentDispatchRecorder` 的 JSON 字段一致）。
///
/// 字段名是**跨端契约**：Android 的 `toolCallsJson` 存
/// `[{name,args,result,elapsedMs,ok}]`，备份导入/诊断脚本都按这些键读。
/// 改键名不会报错，只会让工具明细**静默变空**。
struct AgentToolCallRecord: Codable, Equatable {
    let name: String
    let args: String
    let result: String
    let elapsedMs: Int
    let ok: Bool
}

/// `agent_dispatch_log` 的写入（BACKLOG E4）。
///
/// ## 这张表回答什么
/// 与 `prompt_audit` 互补：
/// - `prompt_audit` 记录**编排内容**（材料清单、指纹、轮数）→「为什么这样回复」
/// - `agent_dispatch_log` 记录**调度过程**（provider/model、起止、完成原因、
///   工具调用明细、事件流）→「AI 是怎么跑的」
///
/// Android 每回合写一条，iOS 此前**一行都没写过**。排「该回复没回复」时
/// 没有证据可查 —— 这正是 E4 要补的。
///
/// ## 为什么写在既有表里
/// 表结构与 Room 共用、有闸门逐字比对，**不能改 schema**。
/// 这里只写既有列，不新增表。
enum AgentDispatchLogStore {

    private static let log = Logger(subsystem: "com.yunian.ai", category: "agent.dispatch")

    /// 写入一条调度日志。失败**不影响对话**，但必须留痕到 Rust 日志
    /// （与 `TurnReceiptStore` 同一套理由：审计失败不能被静默吞掉）。
    static func record(
        companionId: Int64?,
        sessionId: String?,
        dispatchId: String,
        provider: String,
        model: String,
        startedAt: Date,
        completedAt: Date,
        roundsUsed: UInt32,
        finishedReason: String,
        error: String?,
        toolNames: [String],
        toolCalls: [AgentToolCallRecord],
        events: [AgentEvent],
        querySummary: String,
        database: YuNianDatabase?
    ) {
        guard let database else {
            trace("skip: database=nil dispatch=\(dispatchId)")
            return
        }
        let timestamp = Int64(completedAt.timeIntervalSince1970 * 1000)
        do {
            try database.pool.write { db in
                try db.execute(sql: """
                    INSERT INTO agent_dispatch_log
                      (timestamp, companionId, groupId, sessionId, dispatchId,
                       provider, model, startedAtMs, completedAtMs, roundsUsed,
                       finishedReason, error, toolNames, toolCallsJson,
                       eventsJson, querySummary)
                    VALUES (?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        timestamp,
                        companionId,
                        sessionId,
                        dispatchId,
                        provider,
                        model,
                        Int64(startedAt.timeIntervalSince1970 * 1000),
                        timestamp,
                        Int(roundsUsed),
                        finishedReason,
                        error ?? "",
                        toolNames.joined(separator: ","),
                        encodeToolCalls(toolCalls),
                        encodeEvents(events),
                        summarize(querySummary),
                    ])
            }
            trace("ok dispatch=\(dispatchId) reason=\(finishedReason) tools=\(toolCalls.count)")
        } catch {
            log.error("调度日志落库失败：\(error.localizedDescription, privacy: .public)")
            trace("FAIL \(error.localizedDescription) dispatch=\(dispatchId)")
        }
    }

    // MARK: - 纯函数（可单测）

    /// 工具调用明细 → JSON 数组串。空集写 `[]`（与 Android 默认值一致）。
    static func encodeToolCalls(_ calls: [AgentToolCallRecord]) -> String {
        guard !calls.isEmpty else { return "[]" }
        guard let data = try? JSONEncoder().encode(calls),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// 事件流 → `[{kind,text,extra}]`。
    ///
    /// ⚠️ 只保留这三个键：Android 的 `AgentEvent` 序列化后恰好是这三个，
    /// 多写键会让两端的诊断脚本解析出不同结构。
    static func encodeEvents(_ events: [AgentEvent]) -> String {
        guard !events.isEmpty else { return "[]" }
        let rows: [[String: String]] = events.map {
            ["kind": $0.kind, "text": $0.text, "extra": $0.extra]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// 用户消息摘要：前 `limit` 个字符（Android 是前 200 字）。
    ///
    /// 用 `Character` 而不是 UTF-8 字节截断 —— 后者会把一个中文字符切成
    /// 半个字节序列，写进库就是乱码。
    static func summarize(_ query: String, limit: Int = 200) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit))
    }

    // MARK: - 每轮的「谁答的」（第 269 轮）

    /// `turnId → 「模型 · N 轮」`，供聊天页在助手名字下面显示。
    ///
    /// ## 键是 `dispatchId`，不是 `sessionId`
    ///
    /// ⚠️ 这张表里 `sessionId` 存的是 **companionId**（单聊的 conversationId 恒等于它），
    /// 真正的 `turnId` 在 `dispatchId` 里（`ChatSession` 调用时 `dispatchId: turnId`）。
    /// 拿 `sessionId` 去对 `message.turnId` 永远对不上 —— 而且是**静默对不上**：
    /// 界面只是不显示那一行，不会报错。
    ///
    /// ## 只给模型与轮数，**不给 token 数**
    ///
    /// token 在每轮的供应商回执里，而回执**没有落库**：
    /// `prompt_audit` 只存材料清单，`token_usage` 是按天聚合的。
    /// 显示一个估算值却不标注，是在暗示它是真实成本 —— 比不显示更糟。
    /// 真要 token 就去「本轮收据」，那里明说了本机估算与供应商回执两种口径。
    ///
    /// ## 为什么要 `LIMIT`
    ///
    /// `agent_dispatch_log` 只有 `timestamp` 索引，`companionId` 没有 ——
    /// 这查询会扫。聊天页只要显示最近这些回合，200 条足够覆盖一屏往上翻的量。
    static func turnMeta(companionId: Int64, database: YuNianDatabase?) -> [String: String] {
        guard let database else { return [:] }
        let rows = (try? database.pool.read { db in
            try Row.fetchAll(db, sql: """
            SELECT dispatchId, provider, model, roundsUsed
            FROM agent_dispatch_log
            WHERE companionId = ? AND dispatchId != ''
            ORDER BY id DESC
            LIMIT 200
            """, arguments: [companionId])
        }) ?? []

        var out: [String: String] = [:]
        for row in rows {
            guard let turnId: String = row["dispatchId"], !turnId.isEmpty else { continue }
            let provider: String = row["provider"] ?? ""
            let model: String = row["model"] ?? ""
            let rounds: Int = row["roundsUsed"] ?? 0

            // 有模型名就只用模型名；只有 provider 时退回 provider。
            var parts: [String] = []
            let label = model.isEmpty ? provider : model
            if !label.isEmpty { parts.append(label) }
            // 只有多轮（跑过工具调用）才写轮数 —— 写「1 轮」是噪音。
            if rounds > 1 { parts.append("\(rounds) 轮") }
            if !parts.isEmpty { out[turnId] = parts.joined(separator: " · ") }
        }
        return out
    }

    private static func trace(_ message: String) {
        guard let url = try? AppPaths.rustLogURL(),
              let data = "[dispatch] \(message)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
