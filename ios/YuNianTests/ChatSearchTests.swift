import XCTest
@testable import YuNian

/// 聊天内搜索的过滤逻辑（第 258 轮）。
///
/// ## 这组测试守的是什么
/// 这套逻辑**在仓库里存在了很久却没有任何 UI 引用**（见 `ChatView` 里的注释）——
/// 也就是说它从没被真实用户走过。现在接上 UI 了，至少要证明
/// 「搜得到该搜到的、不误伤不该搜到的」。
///
/// 测的是 `ChatViewModel.filter` 这个静态纯函数，不需要构造整个 ViewModel
/// （它依赖 `AppEnvironment`，那是集成层的事）。
final class ChatSearchTests: XCTestCase {

    private func makeMessage(_ text: String, role: AgentHistoryRole = .user) -> ChatSession.Message {
        ChatSession.Message(role: role, text: text)
    }

    // MARK: - 不搜索时原样返回

    func test_emptyQueryReturnsAllMessages() {
        let messages = [makeMessage("你好"), makeMessage("再见")]
        XCTAssertEqual(ChatViewModel.filter(messages, by: "").count, 2)
    }

    func test_whitespaceOnlyQueryIsTreatedAsNoSearch() {
        let messages = [makeMessage("你好"), makeMessage("再见")]
        // 只有空格/换行 = 没搜索。不能因为用户敲了个空格就把列表清空。
        XCTAssertEqual(ChatViewModel.filter(messages, by: "   ").count, 2)
        XCTAssertEqual(ChatViewModel.filter(messages, by: "\n\t ").count, 2)
    }

    // MARK: - 基本命中

    func test_findsSubstringInChineseText() {
        let messages = [
            makeMessage("今天天气很好"),
            makeMessage("我昨天去了公园"),
            makeMessage("天气确实不错"),
        ]
        let hits = ChatViewModel.filter(messages, by: "天气")
        XCTAssertEqual(hits.count, 2)
        XCTAssertTrue(hits.allSatisfy { $0.text.contains("天气") })
    }

    func test_searchIsCaseInsensitive() {
        let messages = [makeMessage("Hello World"), makeMessage("goodbye")]
        // 系统搜索口径：大小写不敏感。
        XCTAssertEqual(ChatViewModel.filter(messages, by: "hello").count, 1)
        XCTAssertEqual(ChatViewModel.filter(messages, by: "HELLO").count, 1)
    }

    func test_queryIsTrimmedBeforeMatching() {
        let messages = [makeMessage("今天天气很好")]
        // 前后空格不该导致搜不到 —— 用户从别处粘贴时很常见。
        XCTAssertEqual(ChatViewModel.filter(messages, by: "  天气  ").count, 1)
    }

    // MARK: - 不该命中的

    func test_noMatchReturnsEmpty() {
        let messages = [makeMessage("今天天气很好")]
        XCTAssertTrue(ChatViewModel.filter(messages, by: "明天").isEmpty)
    }

    func test_emptyTextMessagesNeverMatch() {
        // 图片 / 语音 / 视频消息正文为空。搜索"任何东西"都不该命中它们 ——
        // 否则用户搜一个词，冒出一堆没有文字的气泡，无法理解为什么命中。
        let messages = [
            makeMessage("", role: .user),
            makeMessage("有文字的消息"),
        ]
        let hits = ChatViewModel.filter(messages, by: "消息")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.text, "有文字的消息")
    }

    func test_bothRolesAreSearchable() {
        // 助手说的话同样要能搜到 —— 用户经常想找"它当时怎么回答的"。
        let messages = [
            makeMessage("用户说的天气", role: .user),
            makeMessage("助手也提到天气", role: .assistant),
        ]
        XCTAssertEqual(ChatViewModel.filter(messages, by: "天气").count, 2)
    }

    // MARK: - 顺序与完整性

    func test_preservesOriginalOrder() {
        let messages = [
            makeMessage("天气 1"),
            makeMessage("无关"),
            makeMessage("天气 2"),
            makeMessage("天气 3"),
        ]
        let hits = ChatViewModel.filter(messages, by: "天气")
        XCTAssertEqual(hits.map(\.text), ["天气 1", "天气 2", "天气 3"])
    }

    func test_emptyInputReturnsEmpty() {
        XCTAssertTrue(ChatViewModel.filter([], by: "任何").isEmpty)
    }
}
