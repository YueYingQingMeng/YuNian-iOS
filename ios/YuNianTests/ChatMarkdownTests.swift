import XCTest

/// 聊天正文的行内 Markdown（第 269 轮）。
///
/// ## 这套测试要挡住的三类错
///
/// 1. **换行被折叠**：不加 `.preservingWhitespace` 时 Markdown 会把 `\n`
///    变成空格，多段回复会被挤成一整段 —— 聊天页会立刻变难读。
/// 2. **块级语法被解析**：`- 列表` / `# 标题` 一旦生效，气泡会排成文档，
///    行高与间距突变。必须只解析**行内**。
/// 3. **解析失败整条消息消失**：返回 `nil` 时调用方用原文，
///    不能让一条消息因为半个标记就没了。
@testable import YuNian
final class ChatMarkdownTests: XCTestCase {

    /// 粗体是主力用例 —— 模型与 Aru 导出都用它。
    func testBoldMarkersAreRemoved() throws {
        let raw = "今天：**15:00 开会**、**17:00 上课**。"
        let attributed = try XCTUnwrap(ChatMarkdown.attributed(raw))
        XCTAssertEqual(String(attributed.characters), "今天：15:00 开会、17:00 上课。")
    }

    /// 换行必须保住 —— 折叠成空格会让多段回复变成一大坨。
    func testNewlinesArePreserved() throws {
        let raw = "第一段\n\n第二段"
        let attributed = try XCTUnwrap(ChatMarkdown.attributed(raw))
        let text = String(attributed.characters)
        XCTAssertEqual(text, "第一段\n\n第二段")
        XCTAssertTrue(text.contains("\n"), "换行被折叠了：\(text.debugDescription)")
    }

    /// 块级语法（列表）不能被解析成列表项 —— 只解析行内。
    func testBlockSyntaxIsNotParsed() throws {
        let raw = "- 第一项\n- 第二项"
        let attributed = try XCTUnwrap(ChatMarkdown.attributed(raw))
        // 行内模式下 `-` 原样保留，不会变成 bullet
        XCTAssertEqual(String(attributed.characters), raw)
    }

    /// 普通中文原样通过。
    func testPlainTextPassesThrough() throws {
        let raw = "你好呀，我是小鱼。今天过得怎么样？"
        let attributed = try XCTUnwrap(ChatMarkdown.attributed(raw))
        XCTAssertEqual(String(attributed.characters), raw)
    }

    /// 未闭合的标记不该让整条消息消失；`*` 是普通字符时也要保住。
    func testUnpairedAsteriskSurvives() throws {
        let raw = "**我怎么"
        let attributed = try XCTUnwrap(ChatMarkdown.attributed(raw))
        XCTAssertEqual(String(attributed.characters), raw)
        XCTAssertFalse(String(attributed.characters).isEmpty)
    }

    /// 空串不崩。
    func testEmptyStringIsSafe() {
        let attributed = ChatMarkdown.attributed("")
        XCTAssertEqual(attributed.map { String($0.characters) } ?? "", "")
    }

    /// 行内代码里的 `*` 不该被当成斜体标记 —— 反引号本身是语法，会消失，
    /// 但里面的内容必须原样保留。
    func testInlineCodeContentIsPreserved() throws {
        let raw = "试试 `a * b` 这个写法"
        let attributed = try XCTUnwrap(ChatMarkdown.attributed(raw))
        let text = String(attributed.characters)
        XCTAssertEqual(text, "试试 a * b 这个写法")
        XCTAssertTrue(text.contains("a * b"), "代码里的 `*` 被当成格式吃掉：\(text)")
    }

    /// 孤立的方括号是**真实会出现的**（用户打了一半就发了）。
    /// 无论解析成功还是失败，都不能返回空串。
    func testLoneBracketDoesNotProduceEmptyText() {
        let raw = "看这个 [ 没写完"
        let text = ChatMarkdown.attributed(raw).map { String($0.characters) }
        if let text {
            XCTAssertFalse(text.isEmpty, "解析成功但不能是空串")
        }
        // nil 也行 —— 调用方会用原文
    }
}
