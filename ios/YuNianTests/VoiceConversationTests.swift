import XCTest

/// 语音对话（第 276 轮）：按住说话 → 转文字 → 松手即发 → 朗读这一次回复。
///
/// ## 这套测试挡住的四类错
///
/// 1. **一次性朗读外溢**：按住说话的一次性标记若没消费，下一次普通打字的回复会突然出声。
/// 2. **全局开关反客为主**：用户既然按住了说话，回复必须朗读，不能因为全局开关默认关就静默。
/// 3. **门槛被绕过**：历史没灌完 / 一次进来多条 / 正在朗读别的，都会造成误触发。
/// 4. **标记粘在不可朗读的消息上**：这一轮回复是图片/表情时，标记也应消费掉，不能顺延。
@testable import YuNian
final class VoiceConversationTests: XCTestCase {

    // MARK: - 一次性朗读优先于全局开关

    func testVoiceRequestSpeaksEvenWhenGlobalAutoReadOff() {
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: true, globalAutoRead: false
        )
        XCTAssertTrue(d.shouldSpeak, "按住说话后，回复必须朗读，无视默认关闭的全局开关")
        XCTAssertTrue(d.consumeVoiceRead)
    }

    func testGlobalAutoReadStillWorksWithoutVoiceRequest() {
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: false, globalAutoRead: true
        )
        XCTAssertTrue(d.shouldSpeak, "原有全局自动朗读不能被改动")
        XCTAssertFalse(d.consumeVoiceRead)
    }

    func testNeitherRequestNorGlobalStaysSilent() {
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: false, globalAutoRead: false
        )
        XCTAssertFalse(d.shouldSpeak)
    }

    // MARK: - 基本门槛（防"突然出声"）

    func testHistoryNotLoadedBlocksAll() {
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: false, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: true, globalAutoRead: true
        )
        XCTAssertFalse(d.shouldSpeak, "历史没灌完时进页面不该念历史最后一条")
        XCTAssertFalse(d.consumeVoiceRead, "门槛没过则不消费，标记留给真正的那一轮")
    }

    func testMoreThanOneNewMessageBlocksAll() {
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 2, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: true, globalAutoRead: true
        )
        XCTAssertFalse(d.shouldSpeak, "一次进来多条（如批量刷新）不该朗读")
    }

    func testBusyTtsBlocksAll() {
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: false, voiceReadPending: true, globalAutoRead: true
        )
        XCTAssertFalse(d.shouldSpeak, "正在朗读别的消息时不该抢")
        XCTAssertFalse(d.consumeVoiceRead)
    }

    // MARK: - 一次性标记的消费语义（防外溢）

    func testVoiceRequestConsumedEvenOnNonSpeakableReply() {
        // 这一轮回复是图片/表情：不朗读，但标记必须消费，不能顺延到下一轮。
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: false,
            ttsIdle: true, voiceReadPending: true, globalAutoRead: false
        )
        XCTAssertFalse(d.shouldSpeak)
        XCTAssertTrue(d.consumeVoiceRead, "标记属于这一轮，不可朗读也要消费掉")
    }

    func testConsumedRequestDoesNotLeakToNextTurn() {
        // 模拟两轮：第一轮语音请求触发并被消费；第二轮普通打字、全局开关关。
        let first = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: true, globalAutoRead: false
        )
        XCTAssertTrue(first.shouldSpeak)
        // 消费后第二轮 voiceReadPending 归 false。
        let second = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: true,
            ttsIdle: true, voiceReadPending: false, globalAutoRead: false
        )
        XCTAssertFalse(second.shouldSpeak, "上一轮的朗读请求不能让这一轮突然出声")
    }

    func testNonTextReplyConsumesButDoesNotSpeak() {
        // 这一轮助手回复是图片/表情/空文本：不朗读，但标记照常消费。
        let d = ChatViewModel.voiceReadDecision(
            initialLoadDone: true, messageCountDelta: 1, lastIsAssistantText: false,
            ttsIdle: true, voiceReadPending: true, globalAutoRead: true
        )
        XCTAssertFalse(d.shouldSpeak, "表情/图片/空文本不该被念出来")
        XCTAssertTrue(d.consumeVoiceRead, "标记属于这一轮，不可朗读也要消费")
    }
}
