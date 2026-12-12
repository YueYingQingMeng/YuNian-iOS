import GRDB
import XCTest

/// 群聊的表情与图片（第 280 轮）。
///
/// ## 这套测试要守住的三件事
///
/// 1. **表情靠正文认，不靠 type** —— 表情落库时 `type` 是 `TEXT`
///    （全仓约定），只认 `type == STICKER` 的话群里永远显示 `[12]` 字面量。
/// 2. **图片没有文件引用时不能变成空气泡** —— 旧行、备份丢文件都会到这一步，
///    退回 `[图片]` 文字比"什么都没有"好，用户至少知道这里曾有张图。
/// 3. **落盘命名只有一份规则** —— 群聊与单聊共用 `AttachmentStore`；
///    分叉的后果是"历史装载认不出某些图"，而且只在部分设备上出现。
@testable import YuNian
final class GroupChatMediaTests: XCTestCase {

    // MARK: - 表情协议

    func testStickerEntryIdParsesPlainBracketNumber() {
        XCTAssertEqual(MessageProtocol.stickerEntryId(from: "[12]"), 12)
        XCTAssertEqual(MessageProtocol.stickerEntryId(from: "[0]"), 0,
                       "0 是合法 id：判据不能用 > 0")
    }

    func testStickerEntryIdRejectsLookalikes() {
        XCTAssertNil(MessageProtocol.stickerEntryId(from: "[]"))
        XCTAssertNil(MessageProtocol.stickerEntryId(from: "[abc]"))
        XCTAssertNil(MessageProtocol.stickerEntryId(from: "[12"))
        XCTAssertNil(MessageProtocol.stickerEntryId(from: "12]"))
        XCTAssertNil(MessageProtocol.stickerEntryId(from: "[[12]]"),
                     "双层方括号不是协议写法")
        XCTAssertNil(MessageProtocol.stickerEntryId(from: "我买了[2]个"),
                     "正文中间出现方括号不能被当成表情 —— 那是用户真写的字")
    }

    func testStickerContentRoundTrip() {
        for id: Int64 in [1, 7, 12, 999] {
            XCTAssertEqual(MessageProtocol.stickerEntryId(from: MessageProtocol.stickerContent(entryId: id)), id)
        }
    }

    // MARK: - 图片文字

    func testImageTextFallsBackWhenCaptionEmpty() {
        XCTAssertEqual(MessageProtocol.imageText(caption: ""), MessageProtocol.imageFallbackText)
        XCTAssertEqual(MessageProtocol.imageText(caption: "   \n "), MessageProtocol.imageFallbackText)
        XCTAssertEqual(MessageProtocol.imageText(caption: "看看这个"), "看看这个")
    }

    // MARK: - 形态判定

    private func row(type: String = "TEXT",
                     content: String,
                     link: String? = nil) -> MessageRepository.HistoryRow {
        MessageRepository.HistoryRow(messageId: 1, isFromUser: true, timestamp: 0,
                                     type: type, turnId: nil, content: content,
                                     searchContent: nil, linkString: link, senderId: 0)
    }

    func testClassifyPlainText() {
        XCTAssertEqual(GroupBubble.classify(row(content: "晚上吃什么")), .text("晚上吃什么"))
    }

    /// **关键**：表情落库时 `type` 是 `TEXT`，只按 type 判会漏。
    func testClassifyStickerEvenThoughTypeIsText() {
        XCTAssertEqual(GroupBubble.classify(row(type: "TEXT", content: "[7]")), .sticker(entryId: 7))
    }

    func testClassifyImageWithLink() {
        XCTAssertEqual(GroupBubble.classify(row(type: "IMAGE", content: "", link: "img_1_abc.jpg")),
                       .image(link: "img_1_abc.jpg", caption: MessageProtocol.imageFallbackText))
    }

    func testClassifyImageKeepsCaption() {
        XCTAssertEqual(GroupBubble.classify(row(type: "IMAGE", content: "今天的日落", link: "a.jpg")),
                       .image(link: "a.jpg", caption: "今天的日落"))
    }

    /// 文件引用丢了：退回文字而不是空气泡。
    func testClassifyImageWithoutLinkDegradesToText() {
        XCTAssertEqual(GroupBubble.classify(row(type: "IMAGE", content: "", link: nil)),
                       .text(MessageProtocol.imageFallbackText))
        XCTAssertEqual(GroupBubble.classify(row(type: "IMAGE", content: "", link: "   ")),
                       .text(MessageProtocol.imageFallbackText))
    }

    /// 老行 / 备份来的行可能写小写 —— Android 读端也做 `uppercase()` 容错。
    func testClassifyAcceptsLowercaseImageType() {
        XCTAssertEqual(GroupBubble.classify(row(type: "image", content: "", link: "b.jpg")),
                       .image(link: "b.jpg", caption: MessageProtocol.imageFallbackText))
    }

    func testClassifyEmptyTextIsStillVisible() {
        XCTAssertEqual(GroupBubble.classify(row(content: "")), .text(GroupBubble.emptyTextFallback))
        XCTAssertEqual(GroupBubble.classify(row(content: "  \n ")), .text(GroupBubble.emptyTextFallback))
    }

    // MARK: - 附件落盘

    /// 落盘必须留下文件、扩展名对得上、名字带 `img_` 前缀（历史清理按它认）。
    func testAttachmentStoreWritesFile() throws {
        let attachment = MessageAttachment(kind: .image, data: Data([0xFF, 0xD8, 0xFF]),
                                           url: nil, fileExtension: "jpg")
        let saved = try XCTUnwrap(AttachmentStore.save(attachment))
        defer { try? FileManager.default.removeItem(at: saved.url) }

        XCTAssertTrue(saved.fileName.hasPrefix("img_"), "命名规则要能被历史清理认出来")
        XCTAssertTrue(saved.fileName.hasSuffix(".jpg"), "扩展名要跟着附件走")
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.url.path))
        XCTAssertEqual(try Data(contentsOf: saved.url), attachment.data)
    }

    /// 既没有字节也没有 URL：报失败，而不是写一个 0 字节文件。
    func testAttachmentStoreRejectsEmptyAttachment() {
        let empty = MessageAttachment(kind: .image, data: nil, url: nil, fileExtension: "jpg")
        XCTAssertNil(AttachmentStore.save(empty))
    }
}
