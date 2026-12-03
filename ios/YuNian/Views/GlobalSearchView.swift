import SwiftUI
import GRDB

/// 全局消息搜索 —— 跨所有会话搜历史消息内容。
///
/// ## 为什么需要它
/// 会话列表的搜索只匹配**角色名**和**最后一条消息**；
/// 聊天内搜索只在**当前会话**里找。想找"上周说过的那句话在哪"时，
/// 两者都做不到。
///
/// ## 为什么用 FTS 而不是内存过滤
/// 与聊天内搜索不同，这里要扫的是**全库所有消息**（可能几万条），
/// 不可能全部读进内存。`message_search_index` 是两端共用的 FTS 表，
/// 正是为这个场景设计的。
///
/// ## ⚠️ 索引维护的责任
/// FTS 表没有外键，索引由写入方手工维护（见 `upsertSearchIndex` 的注释）。
/// 若某条消息写入时漏了索引，这里就搜不到 —— 这是与 Android 共用的约束，
/// 不是本页能修的。
struct GlobalSearchView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var scheme

    @State private var query = ""
    @State private var results: [SearchHit] = []
    @State private var isSearching = false

    /// 一条搜索结果。
    private struct SearchHit: Identifiable {
        let id: Int64
        let companionId: Int64
        let companionName: String
        let text: String
        let timestamp: Date
    }

    // 第 260 轮起 `YNTheme` 全用系统语义色，浅深自动切换 —— 不需要判断 scheme。
    private var textPrimary: Color { YNTheme.palette(scheme).textPrimary }
    private var textSecondary: Color { YNTheme.palette(scheme).textSecondary }
    private var textTertiary: Color { YNTheme.palette(scheme).textTertiary }

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    Text("输入关键词，搜索所有会话里的历史消息。")
                        .font(.footnote)
                        .foregroundStyle(textTertiary)
                }
            } else if isSearching {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("搜索中…").font(.footnote).foregroundStyle(textTertiary)
                    }
                }
            } else if results.isEmpty {
                Section {
                    ContentUnavailableView.search(text: query)
                }
            } else {
                Section {
                    ForEach(results) { hit in
                        NavigationLink {
                            ChatView(companionId: hit.companionId)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(hit.companionName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                    Text(hit.timestamp.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(textTertiary)
                                }
                                Text(hit.text)
                                    .font(.footnote)
                                    .foregroundStyle(textSecondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("\(results.count) 条结果")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(YNCanvas())
        .navigationTitle("搜索消息")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索所有聊天记录")
        .onChange(of: query) { _, newValue in
            runSearch(newValue)
        }
    }

    // MARK: - 搜索

    private func runSearch(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let database = environment.database else {
            results = []
            return
        }
        isSearching = true
        Task {
            defer { isSearching = false }
            do {
                let ids = try database.searchMessageIds(matching: trimmed, limit: 100)
                results = try loadHits(ids: ids, database: database)
            } catch {
                results = []
            }
        }
    }

    /// 把消息 id 翻译成可展示的结果（角色名 + 正文 + 时间）。
    private func loadHits(ids: [Int64], database: YuNianDatabase) throws -> [SearchHit] {
        guard !ids.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let sql = """
            SELECT m.id AS id, m.conversationId AS companionId, m.timestamp AS ts,
                   b.content AS content, c.name AS name
            FROM messages m
            LEFT JOIN message_bodies b ON b.messageId = m.id
            LEFT JOIN companions c ON c.id = m.conversationId
            WHERE m.id IN (\(placeholders))
              AND UPPER(m.type) NOT IN ('REASONING', 'TOOL_ACTIVITY')
            ORDER BY m.timestamp DESC
            """
        let rows = try database.pool.read { db in
            try GRDB.Row.fetchAll(db, sql: sql, arguments: StatementArguments(ids))
        }
        return rows.compactMap { r in
            guard let id = r["id"] as Int64?,
                  let companionId = r["companionId"] as Int64? else { return nil }
            let content = (r["content"] as String?) ?? ""
            guard !content.isEmpty else { return nil }
            let ts = (r["ts"] as Int64?) ?? 0
            return SearchHit(
                id: id,
                companionId: companionId,
                companionName: (r["name"] as String?) ?? "未知角色",
                text: content,
                timestamp: Date(timeIntervalSince1970: Double(ts) / 1000)
            )
        }
    }
}
