import Foundation

/// 聊天记录迁移 —— 把**别的 App 的导出**转成予念的会话。
///
/// # 为什么要做
///
/// 用户换 App 时最痛的不是"重新开始"，是**舍不得那几百条对话**。
/// 没有导入，迁移成本高到直接劝退；有了导入，切换只是点一下。
/// Aru（Polaris）为此专门做了一整套断点续传的导入链
/// （`chatgpt_import_checkpoint` / `claude_import_checkpoint` / `archive_import_*`），
/// 说明这不是边缘功能。
///
/// # 支持什么
///
/// | 来源 | 文件 | 判定依据 |
/// |---|---|---|
/// | ChatGPT | `conversations.json` | 顶层是数组，元素有 `mapping` + `current_node` |
/// | Claude | `conversations.json` | 顶层是数组，元素有 `chat_messages` + `uuid` |
/// | 通用 Markdown / 纯文本 | `.md` / `.txt` | 逐行 `**User:**` / `User:` 这类说话人标记 |
///
/// # 为什么先只做解析
///
/// 落库会碰到 `companions` / `messages` / `message_bodies` / `conversation_summary`
/// 四张表，且要处理"同名角色是合并还是新建"。那属于**产品决策**，
/// 解析层不该替它做决定 —— 所以这里只产出规范化的中间结构，
/// 由界面预览后再决定怎么落。
///
/// # 证据边界
///
/// 两种 JSON 的字段名来自各自的官方导出（ChatGPT 设置 → 数据控制 → 导出；
/// Claude 设置 → 隐私 → 导出数据），**不是从 Aru 二进制里猜的**。
/// 格式可能随对方产品迭代变化 —— 所以解析失败必须**给出具体原因**，不能静默返回空。
enum ConversationImporter {

    // MARK: - 中间结构

    /// 一条待导入的消息。
    struct ImportedMessage: Equatable {
        var isFromUser: Bool
        var text: String
        /// 毫秒时间戳。缺失时用上一条 + 1 秒兜底（保持顺序，不造出"同一时刻"）。
        var timestampMs: Int64
    }

    /// 一个待导入的会话。
    struct ImportedConversation: Equatable, Identifiable {
        var id: String
        var title: String
        var createdAtMs: Int64
        var messages: [ImportedMessage]

        var messageCount: Int { messages.count }
        var userMessageCount: Int { messages.filter(\.isFromUser).count }
        var assistantMessageCount: Int { messages.count - userMessageCount }
    }

    /// 解析结果。**区分"没有会话"和"解析失败"** —— 前者是正常空导出，后者要告诉用户为什么。
    enum Outcome: Equatable {
        case success([ImportedConversation])
        /// 认不出格式。`hint` 是给人看的一句话，不是错误码。
        case unrecognized(hint: String)
    }

    /// 来源格式。界面据此显示不同的说明文案。
    enum Source: String, Equatable {
        case chatGPT = "ChatGPT"
        case claude = "Claude"
        case markdown = "Markdown / 纯文本"
    }

    // MARK: - 入口

    /// 按内容自动判定格式并解析。
    ///
    /// 判定顺序有讲究：**先看 JSON 再看文本**。
    /// 因为 JSON 也可能长得像 Markdown（大括号多了去了），
    /// 但 Markdown 不可能解析成合法 JSON —— 先试 JSON 能少一次误判。
    static func `import`(bytes: Data) -> (source: Source?, outcome: Outcome) {
        guard !bytes.isEmpty else {
            return (nil, .unrecognized(hint: "文件是空的。"))
        }

        // 巨大导出里常见 UTF-8 BOM，`JSONSerialization` 会直接报错
        let data = strippingBOM(bytes)

        if let root = try? JSONSerialization.jsonObject(with: data) {
            if let array = root as? [[String: Any]] {
                if let conversations = parseChatGPT(array) {
                    return (.chatGPT, .success(conversations))
                }
                if let conversations = parseClaude(array) {
                    return (.claude, .success(conversations))
                }
                return (nil, .unrecognized(
                    hint: "这是一个 JSON 数组，但既不像 ChatGPT 导出（缺 `mapping` / `current_node`），"
                        + "也不像 Claude 导出（缺 `chat_messages`）。"
                ))
            }
            // 单条会话对象（有人手工从导出里挑了一条）
            if let object = root as? [String: Any] {
                if let conversation = parseChatGPTConversation(object) {
                    return (.chatGPT, .success([conversation]))
                }
                if let conversation = parseClaudeConversation(object) {
                    return (.claude, .success([conversation]))
                }
            }
            return (nil, .unrecognized(hint: "这是一个 JSON 对象，但没有可识别的会话结构。"))
        }

        // 不是 JSON —— 按文本处理
        guard let text = String(data: data, encoding: .utf8) else {
            return (nil, .unrecognized(hint: "既不是 JSON，也不是 UTF-8 文本（可能是图片或压缩包）。"))
        }
        let conversations = parseMarkdown(text)
        guard !conversations.isEmpty else {
            return (nil, .unrecognized(
                hint: "没找到任何说话人标记。支持 `**User:**` / `**Assistant:**`、"
                    + "`User:` / `Assistant:`、`用户:` / `助手:` 这几种写法。"
            ))
        }
        return (.markdown, .success(conversations))
    }

    /// 便捷重载：直接给文件 URL。
    static func `import`(contentsOf url: URL) throws -> (source: Source?, outcome: Outcome) {
        `import`(bytes: try Data(contentsOf: url))
    }

    /// 把选中的多个会话按时间合并成一串消息。
    ///
    /// ## 为什么需要它
    ///
    /// 予念的一个角色只有**一条** chat 会话（`conversationId == companionId`）。
    /// 而一份导出里通常有几十个会话 —— 全导进同一个角色就得合并。
    ///
    /// 合并规则：**按时间升序**，时间相同则按会话在入参里的顺序（稳定排序）。
    /// 不按时间排的话，用户会看到"2024 年 3 月"排在"2023 年 12 月"后面。
    ///
    /// 文本格式没有真实时间（是用序号造的），所以多选时**不要**混着导 ——
    /// 界面在这种情况下只允许选一个。
    static func mergedMessages(_ conversations: [ImportedConversation]) -> [ImportedMessage] {
        conversations
            .enumerated()
            .flatMap { index, conversation in
                conversation.messages.map { (index, $0) }
            }
            // 稳定排序：`sorted(by:)` 在 Swift 里不保证稳定，
            // 所以显式带上会话序号做次键。
            .sorted { lhs, rhs in
                if lhs.1.timestampMs != rhs.1.timestampMs {
                    return lhs.1.timestampMs < rhs.1.timestampMs
                }
                return lhs.0 < rhs.0
            }
            .map(\.1)
    }

    // MARK: - ChatGPT

    /// ChatGPT 导出：`[{title, create_time, mapping, current_node}, ...]`
    ///
    /// 返回 `nil` 表示**这个数组不是 ChatGPT 格式**（而不是"没有会话"）。
    /// 调用方据此决定要不要再试 Claude。
    private static func parseChatGPT(_ array: [[String: Any]]) -> [ImportedConversation]? {
        guard !array.isEmpty else { return nil }
        // 至少一个元素同时有 mapping 和 current_node 才认
        guard array.contains(where: { $0["mapping"] is [String: Any] && $0["current_node"] != nil }) else {
            return nil
        }
        return array.compactMap(parseChatGPTConversation)
    }

    private static func parseChatGPTConversation(_ object: [String: Any]) -> ImportedConversation? {
        guard let mapping = object["mapping"] as? [String: Any] else { return nil }

        let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "未命名对话"
        let createdAtMs = epochMs(object["create_time"]) ?? 0
        let id = (object["id"] as? String) ?? "chatgpt-\(title.hashValue)"

        // 从 `current_node` 沿 parent 回溯到根，再反转 —— 这才是这条对话的**实际分支**。
        // 直接遍历 mapping 会拿到所有分叉，包括用户重生成后丢弃的那些。
        var path: [[String: Any]] = []
        var cursor = object["current_node"] as? String
        var guardCount = 0
        let guardLimit = mapping.count + 1   // 防环：正常链条不可能比节点总数还长
        while let nodeId = cursor, guardCount < guardLimit,
              let node = mapping[nodeId] as? [String: Any] {
            path.append(node)
            cursor = node["parent"] as? String
            guardCount += 1
        }

        // 没有 current_node（老导出）就退化成"全按插入顺序"——
        // 顺序可能不对，但比丢掉整个会话强。
        let ordered: [[String: Any]]
        if path.isEmpty {
            ordered = mapping.values.compactMap { $0 as? [String: Any] }
        } else {
            ordered = path.reversed()
        }

        var messages: [ImportedMessage] = []
        var lastTimestamp: Int64 = createdAtMs
        for node in ordered {
            guard let message = node["message"] as? [String: Any] else { continue }
            guard let text = chatGPTText(message), !text.isEmpty else { continue }

            let role = ((message["author"] as? [String: Any])?["role"] as? String) ?? ""
            // system / tool 在予念里没有对应角色 —— 不是"丢弃用户内容"，
            // 而是这两种消息本来就不是对话内容（自定义指令 / 工具回执）。
            guard role == "user" || role == "assistant" else { continue }

            let ts = epochMs(message["create_time"]) ?? (lastTimestamp + 1000)
            lastTimestamp = ts
            messages.append(ImportedMessage(isFromUser: role == "user", text: text, timestampMs: ts))
        }

        guard !messages.isEmpty else { return nil }
        return ImportedConversation(
            id: id,
            title: title,
            createdAtMs: createdAtMs > 0 ? createdAtMs : messages[0].timestampMs,
            messages: messages
        )
    }

    /// 取出 ChatGPT 消息的正文。
    ///
    /// `content.content_type` 有多种；这里只认能变成文字的两种：
    /// - `text` —— `parts` 是字符串数组，正常拼接
    /// - `multimodal_text` —— `parts` 里字符串保留，图片占位对象**转成一句说明**
    ///   （直接丢会让人以为消息断了）
    ///
    /// 其余类型（`code` / `execution_output` / `thoughts` / `tether_browsing_display`）
    /// 不是对话内容，返回 `nil` 由调用方跳过。
    private static func chatGPTText(_ message: [String: Any]) -> String? {
        guard let content = message["content"] as? [String: Any] else { return nil }
        let type = content["content_type"] as? String
        guard type == "text" || type == "multimodal_text" else { return nil }
        guard let parts = content["parts"] as? [Any] else { return nil }

        let pieces: [String] = parts.compactMap { part in
            if let string = part as? String { return string }
            if let object = part as? [String: Any],
               let kind = object["content_type"] as? String {
                return "[\(kind)]"
            }
            return nil
        }
        let text = pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - Claude

    private static func parseClaude(_ array: [[String: Any]]) -> [ImportedConversation]? {
        guard !array.isEmpty else { return nil }
        guard array.contains(where: { $0["chat_messages"] is [Any] }) else { return nil }
        return array.compactMap(parseClaudeConversation)
    }

    private static func parseClaudeConversation(_ object: [String: Any]) -> ImportedConversation? {
        guard let raw = object["chat_messages"] as? [Any] else { return nil }

        let title = ((object["name"] as? String) ?? (object["summary"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "未命名对话"
        let createdAtMs = iso8601Ms(object["created_at"]) ?? 0
        let id = (object["uuid"] as? String) ?? "claude-\(title.hashValue)"

        var messages: [ImportedMessage] = []
        var lastTimestamp = createdAtMs
        for case let item as [String: Any] in raw {
            let sender = (item["sender"] as? String) ?? ""
            // Claude 的 `human` 才是用户；`assistant` 是模型。
            guard sender == "human" || sender == "assistant" else { continue }

            let text = claudeText(item)
            guard let text, !text.isEmpty else { continue }

            let ts = iso8601Ms(item["created_at"]) ?? (lastTimestamp + 1000)
            lastTimestamp = ts
            messages.append(ImportedMessage(
                isFromUser: sender == "human",
                text: text,
                timestampMs: ts
            ))
        }

        guard !messages.isEmpty else { return nil }
        return ImportedConversation(
            id: id,
            title: title,
            createdAtMs: createdAtMs > 0 ? createdAtMs : messages[0].timestampMs,
            messages: messages
        )
    }

    /// Claude 导出里 `text` 和 `content` 同时存在且内容重复，**优先用 `text`** 避免拼两遍。
    private static func claudeText(_ item: [String: Any]) -> String? {
        if let text = item["text"] as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        guard let blocks = item["content"] as? [Any] else { return nil }
        let pieces: [String] = blocks.compactMap { block in
            guard let object = block as? [String: Any] else { return nil }
            guard (object["type"] as? String) == "text" else { return nil }
            return object["text"] as? String
        }
        let joined = pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    // MARK: - Markdown / 纯文本

    /// 逐行找说话人标记，把后续内容归到当前说话人名下。
    ///
    /// 支持的标记（大小写不敏感，允许 `**` / `*` 包裹，允许中英文冒号）：
    /// `User` / `Human` / `用户` / `我` → 用户；
    /// `Assistant` / `AI` / `Claude` / `ChatGPT` / `助手` / `你` → 助手。
    ///
    /// **连续的同一说话人段落会合并** —— 导出工具常有空行，
    /// 不合并会把一条消息拆成好几条。
    ///
    /// ⚠️ 标记行**冒号后面可能还有正文**（`**User:** 你好` 是最常见的写法）。
    /// 第一版把冒号后的内容丢掉了，结果每条消息都是空的、整个文件解析出 0 个会话 ——
    /// 所以这里必须把 `rest` 当成这个块的第一行。
    static func parseMarkdown(_ text: String) -> [ImportedConversation] {
        var messages: [ImportedMessage] = []
        var current: (isFromUser: Bool, lines: [String])?

        func flush() {
            guard let block = current else { return }
            let body = block.lines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                messages.append(ImportedMessage(
                    isFromUser: block.isFromUser,
                    text: body,
                    // 文本格式没有时间 —— 用序号造单调递增的时间戳，
                    // 保证顺序稳定且不出现"同一毫秒"
                    timestampMs: Int64(messages.count) * 1000
                ))
            }
            current = nil
        }

        for line in text.components(separatedBy: .newlines) {
            guard let marker = speakerMarker(line) else {
                // 第一个说话人标记之前的开场白直接忽略（通常是导出说明）
                current?.lines.append(line)
                continue
            }

            if let block = current, block.isFromUser == marker.isFromUser {
                // 同一人继续说 —— 合并，但冒号后的正文不能丢
                if !marker.rest.isEmpty { current?.lines.append(marker.rest) }
                continue
            }

            flush()
            current = (marker.isFromUser, marker.rest.isEmpty ? [] : [marker.rest])
        }
        flush()

        guard !messages.isEmpty else { return [] }
        return [ImportedConversation(
            id: "text-\(text.count)-\(messages.count)",
            title: "导入的对话",
            createdAtMs: 0,
            messages: messages
        )]
    }

    /// 判断一行是不是说话人标记；是则返回**说话人身份 + 冒号后的正文**。
    ///
    /// 返回 `nil` 表示这一行不是标记（是上一段消息的续行）。
    private static func speakerMarker(_ line: String) -> (isFromUser: Bool, rest: String)? {
        var s = line.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }

        // 去掉 Markdown 的粗体/斜体包裹
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        if s.hasPrefix("*") || s.hasPrefix("_") {
            s = String(s.dropFirst())
        }
        s = s.trimmingCharacters(in: .whitespaces)

        guard let colonIndex = s.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
        let name = s[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
        // 上限 20 是防「这行其实是一句带冒号的话」——
        // 正常说话人名字不会这么长，而句子很可能有。
        guard !name.isEmpty, name.count <= 20 else { return nil }

        let rest = String(s[s.index(after: colonIndex)...])
            .trimmingCharacters(in: .whitespaces)

        let userNames: Set<String> = ["user", "human", "me", "用户", "我"]
        let assistantNames: Set<String> = ["assistant", "ai", "bot", "claude", "chatgpt", "gpt", "助手", "你", "模型"]

        if userNames.contains(name) { return (true, rest) }
        if assistantNames.contains(name) { return (false, rest) }
        return nil
    }

    // MARK: - 小工具

    private static func strippingBOM(_ data: Data) -> Data {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        guard data.count >= 3, Array(data.prefix(3)) == bom else { return data }
        return data.dropFirst(3)
    }

    /// ChatGPT 的 `create_time` 是**秒**（Double），要转毫秒。
    ///
    /// 判据：小于 10 位数当秒（约到 2286 年），否则已经是毫秒。
    private static func epochMs(_ value: Any?) -> Int64? {
        switch value {
        case let double as Double where double > 0:
            return double < 1e11 ? Int64(double * 1000) : Int64(double)
        case let int as Int where int > 0:
            return int < 100_000_000_000 ? Int64(int) * 1000 : Int64(int)
        case let number as NSNumber where number.doubleValue > 0:
            let double = number.doubleValue
            return double < 1e11 ? Int64(double * 1000) : Int64(double)
        default:
            return nil
        }
    }

    /// Claude 用 ISO-8601 字符串（`2024-01-01T00:00:00.000000Z`）。
    ///
    /// 注意**不能用** `ISO8601DateFormatter` 的默认配置：它不认 6 位小数秒。
    /// 这里手写四个候选格式依次尝试。
    private static func iso8601Ms(_ value: Any?) -> Int64? {
        guard let string = value as? String, !string.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        for format in [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS'Z'",
            "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
            "yyyy-MM-dd'T'HH:mm:ssZ",
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) {
                return Int64(date.timeIntervalSince1970 * 1000)
            }
        }
        return nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
