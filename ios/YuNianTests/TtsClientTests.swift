import GRDB
import XCTest

/// `TtsClient` 的纯逻辑规格（协议规整 / 音频嗅探 / 文本清理）。
///
/// 权威来源：`OpenAiCompatibleTtsProvider.kt` 与 `MiMoTtsProvider.kt`。
/// 这些函数**不发请求**，所以能在模拟器上直接验；
/// 真正的网络路径只能靠真机 + 一条真实语音渠道验收。
@testable import YuNian
final class TtsClientTests: XCTestCase {

    // MARK: - OpenAI 兼容：地址规整

    func testSpeechUrlFromBaseWithV1() {
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("https://api.openai.com/v1")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
    }

    func testSpeechUrlFromBareHost() {
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("https://api.openai.com")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
    }

    /// 尾斜杠要吃掉（预设里的 baseUrl 大多带 `/`）。
    func testSpeechUrlTrimsTrailingSlash() {
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("https://api.openai.com/v1/")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
    }

    func testSpeechUrlAlreadySpeech() {
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("https://api.openai.com/v1/audio/speech")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
    }

    func testSpeechUrlFromV1Audio() {
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("https://api.openai.com/v1/audio")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
    }

    /// 未知路径一律拒绝 —— 猜错的后果是把密钥发到没预期的路径上。
    func testSpeechUrlRejectsUnknownPath() {
        XCTAssertNil(TtsClient.normalizeSpeechUrl("https://api.openai.com/v1/other"))
        XCTAssertNil(TtsClient.normalizeSpeechUrl("https://api.openai.com/v2"))
    }

    /// 公网 http 不允许（明文 key 不该出网），私网 http 允许（本机 TTS 服务）。
    func testSpeechUrlAllowsHttpOnlyForPrivateHosts() {
        XCTAssertNil(TtsClient.normalizeSpeechUrl("http://api.openai.com/v1"))
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("http://192.168.1.9:8080/v1")?.absoluteString,
            "http://192.168.1.9:8080/v1/audio/speech"
        )
        XCTAssertEqual(
            TtsClient.normalizeSpeechUrl("http://localhost:8000")?.absoluteString,
            "http://localhost:8000/v1/audio/speech"
        )
    }

    /// 带 query / fragment / userInfo 的一律拒绝。
    func testSpeechUrlRejectsQueryAndFriends() {
        XCTAssertNil(TtsClient.normalizeSpeechUrl("https://api.openai.com/v1?x=1"))
        XCTAssertNil(TtsClient.normalizeSpeechUrl("https://api.openai.com/v1#f"))
        XCTAssertNil(TtsClient.normalizeSpeechUrl("https://u:p@api.openai.com/v1"))
    }

    func testSpeechUrlRejectsEmptyAndRelative() {
        XCTAssertNil(TtsClient.normalizeSpeechUrl(""))
        XCTAssertNil(TtsClient.normalizeSpeechUrl("   "))
        XCTAssertNil(TtsClient.normalizeSpeechUrl("api.openai.com/v1"))
    }

    // MARK: - 私网判定

    func testIsPrivateHost() {
        for host in ["localhost", "::1", "127.0.0.1", "10.0.0.5", "172.16.3.4",
                     "172.31.255.254", "192.168.1.1", "169.254.1.1"] {
            XCTAssertTrue(TtsClient.isPrivateHost(host), "\(host) 应判为私网")
        }
        for host in ["api.openai.com", "8.8.8.8", "172.32.0.1", "172.15.0.1",
                     "192.169.0.1", "11.0.0.1", "127.0.0", "192.168.1"] {
            XCTAssertFalse(TtsClient.isPrivateHost(host), "\(host) 不该判为私网")
        }
    }

    // MARK: - 音频嗅探

    private func riffWave() -> Data {
        Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00,
              0x57, 0x41, 0x56, 0x45])
    }

    func testIsLikelyAudioBodyByMagic() {
        XCTAssertTrue(TtsClient.isLikelyAudioBody(riffWave(), contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data([0x49, 0x44, 0x33, 0x04]),
                                                  contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data([0xFF, 0xFB, 0x90, 0x00]),
                                                  contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data([0xFF, 0xF3, 0x90, 0x00]),
                                                  contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data([0x66, 0x4C, 0x61, 0x43]),
                                                  contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data([0x4F, 0x67, 0x67, 0x53]),
                                                  contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data([0xFF, 0xF1, 0x50, 0x80]),
                                                  contentType: ""))
    }

    /// Content-Type 说是 JSON/HTML → 一定是错误体，哪怕字节很长。
    func testIsLikelyAudioBodyRejectsJsonAndHtml() {
        let longJson = Data(repeating: 0x41, count: 500)
        XCTAssertFalse(TtsClient.isLikelyAudioBody(longJson, contentType: "application/json"))
        XCTAssertFalse(TtsClient.isLikelyAudioBody(longJson, contentType: "text/html; charset=utf-8"))
        XCTAssertFalse(TtsClient.isLikelyAudioBody(longJson, contentType: "text/plain"))
        XCTAssertFalse(TtsClient.isLikelyAudioBody(longJson, contentType: "application/xml"))
    }

    func testIsLikelyAudioBodyAcceptsAudioContentType() {
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data(repeating: 0x01, count: 4),
                                                  contentType: "audio/mpeg"))
    }

    /// 没有魔数也没有 Content-Type：短片判为错误体，长片放行。
    func testIsLikelyAudioBodyFallsBackToLength() {
        XCTAssertFalse(TtsClient.isLikelyAudioBody(Data(repeating: 0x01, count: 10),
                                                   contentType: ""))
        XCTAssertTrue(TtsClient.isLikelyAudioBody(Data(repeating: 0x01, count: 200),
                                                  contentType: ""))
    }

    // MARK: - MiMo

    func testMimoBaseUrlAcceptsWhitelistedHosts() {
        XCTAssertEqual(
            TtsClient.normalizeMimoBaseUrl("https://api.xiaomimimo.com/v1")?.absoluteString,
            "https://api.xiaomimimo.com/v1"
        )
        XCTAssertEqual(
            TtsClient.normalizeMimoBaseUrl("https://token-plan-cn.xiaomimimo.com/")?.absoluteString,
            "https://token-plan-cn.xiaomimimo.com/v1"
        )
    }

    func testMimoBaseUrlRejectsEverythingElse() {
        XCTAssertNil(TtsClient.normalizeMimoBaseUrl("http://api.xiaomimimo.com/v1"),
                     "非 https 一律拒绝")
        XCTAssertNil(TtsClient.normalizeMimoBaseUrl("https://api.openai.com/v1"),
                     "白名单外的主机一律拒绝")
        XCTAssertNil(TtsClient.normalizeMimoBaseUrl("https://api.xiaomimimo.com/v1/chat"),
                     "路径只允许空或 /v1")
        XCTAssertNil(TtsClient.normalizeMimoBaseUrl("https://api.xiaomimimo.com/v1?x=1"))
        XCTAssertNil(TtsClient.normalizeMimoBaseUrl("https://api.xiaomimimo.com:8443/v1"))
        XCTAssertNil(TtsClient.normalizeMimoBaseUrl(""))
    }

    func testMimoModelNormalize() {
        XCTAssertEqual(TtsClient.normalizeMimoModel("mimo-v2.5-tts"), "mimo-v2.5-tts")
        XCTAssertEqual(TtsClient.normalizeMimoModel("MiMo-V2.5-TTS"), "mimo-v2.5-tts")
        XCTAssertEqual(TtsClient.normalizeMimoModel("mimo-v2.5-tts-voicedesign"),
                       "mimo-v2.5-tts-voicedesign")
        XCTAssertEqual(TtsClient.normalizeMimoModel("mimo-v2.5-tts-voiceclone"),
                       "mimo-v2.5-tts-voiceclone")
        XCTAssertEqual(TtsClient.normalizeMimoModel("gpt-4o"), "mimo-v2.5-tts",
                       "认不出来的模型回落到默认 TTS 模型")
        XCTAssertEqual(TtsClient.normalizeMimoModel(""), "mimo-v2.5-tts")
    }

    func testExtractMimoAudioBase64() {
        let json = #"{"choices":[{"message":{"audio":{"data":"QUJD"}}}]}"#
        XCTAssertEqual(TtsClient.extractMimoAudioBase64(Data(json.utf8)), "QUJD")

        XCTAssertNil(TtsClient.extractMimoAudioBase64(Data(#"{"choices":[]}"#.utf8)))
        XCTAssertNil(TtsClient.extractMimoAudioBase64(Data(#"{"error":{"message":"x"}}"#.utf8)))
        XCTAssertNil(TtsClient.extractMimoAudioBase64(Data("not json".utf8)))
    }

    // MARK: - 协议判定

    func testResolveProtocol() {
        XCTAssertEqual(TtsClient.resolveProtocol(.auto, provider: "XIAOMI"), .mimo)
        XCTAssertEqual(TtsClient.resolveProtocol(.auto, provider: "OPENAI"), .openai)
        XCTAssertEqual(TtsClient.resolveProtocol(.auto, provider: "CUSTOM"), .openai)
        // 显式选择优先于 provider 推断
        XCTAssertEqual(TtsClient.resolveProtocol(.openai, provider: "XIAOMI"), .openai)
        XCTAssertEqual(TtsClient.resolveProtocol(.mimo, provider: "OPENAI"), .mimo)
    }

    // MARK: - 超时预算（逐字对应 TimeoutBudgets.ttsSynthTimeoutMs）

    func testSynthTimeout() {
        XCTAssertEqual(TtsClient.synthTimeout(textLength: 0), 30)
        XCTAssertEqual(TtsClient.synthTimeout(textLength: 10), 30)
        XCTAssertEqual(TtsClient.synthTimeout(textLength: 100), 100)
        XCTAssertEqual(TtsClient.synthTimeout(textLength: 1000), 180)
    }

    // MARK: - 文本清理

    func testCleanTextRemovesStickerIdsAndImageMarkers() {
        XCTAssertEqual(TtsClient.cleanText("你好[12]呀"), "你好呀")
        XCTAssertEqual(TtsClient.cleanText("[图片]"), "")
        XCTAssertEqual(TtsClient.cleanText("[[生图: 一只猫]] 好看"), "好看",
                       "双层方括号要整体吃掉，不能留下孤立的 ]")
        XCTAssertEqual(TtsClient.cleanText("今天**很好**"), "今天很好")
    }

    /// 括号内容默认**保留**（与 Android `skipParentheses` 默认 false 一致）。
    func testCleanTextKeepsParenthesesByDefault() {
        XCTAssertEqual(TtsClient.cleanText("（轻轻抱住你）我在"), "（轻轻抱住你）我在")
        XCTAssertEqual(TtsClient.cleanText("（轻轻抱住你）我在", skipParentheses: true), "我在")
        XCTAssertEqual(TtsClient.cleanText("(hug) hi", skipParentheses: true), "hi")
    }

    func testCleanTextRemovesAngleTags() {
        XCTAssertEqual(TtsClient.cleanText("<thinking>嗯</thinking>好"), "嗯好")
    }

    func testCleanTextTrims() {
        XCTAssertEqual(TtsClient.cleanText("   \n 你好 \n "), "你好")
    }

    // MARK: - 错误文案

    func testServerMessageExtraction() {
        let body = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
        XCTAssertEqual(TtsClient.serverMessage(body), "Invalid API key")
        XCTAssertEqual(TtsClient.serverMessage(Data(#"{"message":"boom"}"#.utf8)), "boom")
        XCTAssertEqual(TtsClient.serverMessage(Data(#"{"error":{"type":"bad"}}"#.utf8)), "bad")
        XCTAssertNil(TtsClient.serverMessage(Data("not json".utf8)))
    }

    /// 不支持的两个模型要给出**能照着做**的提示，而不是抛一句"失败"。
    func testUnsupportedModelMessageMentionsFallback() {
        let message = TtsClient.TtsError
            .unsupportedModel(TtsClient.mimoModelVoiceClone).message
        XCTAssertTrue(message.contains("mimo-v2.5-tts"))
    }

    /// 没有可朗读的文字时提前退出（不发请求）。
    func testSynthesizeRejectsEmptyText() async {
        let plan = TtsClient.Plan(
            baseUrl: "https://api.openai.com/v1",
            apiKey: "sk-test",
            model: "tts-1",
            provider: "OPENAI",
            proto: .openai,
            voice: "alloy",
            format: .mp3,
            text: "   "
        )
        do {
            _ = try await TtsClient().synthesize(plan)
            XCTFail("空文本不该发起请求")
        } catch {
            XCTAssertEqual(error as? TtsClient.TtsError, TtsClient.TtsError.emptyText)
        }
    }

    /// 没密钥同样提前退出。
    func testSynthesizeRejectsMissingKey() async {
        let plan = TtsClient.Plan(
            baseUrl: "https://api.openai.com/v1",
            apiKey: "",
            model: "tts-1",
            provider: "OPENAI",
            proto: .openai,
            voice: "alloy",
            format: .mp3,
            text: "你好"
        )
        do {
            _ = try await TtsClient().synthesize(plan)
            XCTFail("没有密钥不该发起请求")
        } catch {
            XCTAssertEqual(error as? TtsClient.TtsError, TtsClient.TtsError.missingKey)
        }
    }

    /// 音色复刻模型没有样本时必须**在触网之前**明确报错。
    ///
    /// ⚠️ 第 258 轮行为变更：此前 voiceclone / voicedesign 一律报
    /// `unsupportedModel`（当时未实现）。现在两者都支持了，
    /// 缺样本/缺描述是新的失败面。这条测试守住"发请求前就拦下"。
    func testSynthesizeRejectsVoiceCloneModelWithoutSample() async {
        let plan = TtsClient.Plan(
            baseUrl: "https://api.xiaomimimo.com/v1",
            apiKey: "k",
            model: TtsClient.mimoModelVoiceClone,
            provider: "XIAOMI",
            proto: .mimo,
            voice: "mimo_default",
            format: .wav,
            text: "你好"
        )
        do {
            _ = try await TtsClient().synthesize(plan)
            XCTFail("没有参考音频不该发起请求")
        } catch {
            XCTAssertEqual(error as? TtsClient.TtsError,
                           TtsClient.TtsError.missingVoiceSample)
        }
    }

    /// 音色设计模型没有描述时同样要在触网前拦下。
    func testSynthesizeRejectsVoiceDesignModelWithoutDescription() async {
        let plan = TtsClient.Plan(
            baseUrl: "https://api.xiaomimimo.com/v1",
            apiKey: "k",
            model: TtsClient.mimoModelVoiceDesign,
            provider: "XIAOMI",
            proto: .mimo,
            voice: "",
            format: .wav,
            text: "你好"
        )
        do {
            _ = try await TtsClient().synthesize(plan)
            XCTFail("没有音色描述不该发起请求")
        } catch {
            XCTAssertEqual(error as? TtsClient.TtsError,
                           TtsClient.TtsError.missingVoiceDesign)
        }
    }

    // MARK: - 设置项

    func testTtsSettingsRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ttssettings_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let database = try YuNianDatabase(databaseURL: tmpDir.appendingPathComponent("yunian_database"))
        let repo = ApiConfigRepository(database: database)

        // 默认值：与 Android 的 ChatTtsConfig 默认一致
        let empty = TtsSettings.load(from: repo)
        XCTAssertEqual(empty.voice, "")
        XCTAssertEqual(empty.proto, .auto)
        XCTAssertEqual(empty.format, .mp3)
        XCTAssertFalse(empty.skipParentheses)

        var saved = TtsSettings()
        saved.voice = "冰糖"
        saved.proto = .mimo
        saved.format = .wav
        saved.skipParentheses = true
        try saved.save(to: repo)

        XCTAssertEqual(TtsSettings.load(from: repo), saved)
    }

    /// 关掉 skipParentheses 后，键要被**删掉**（而不是留一个 "0"）。
    func testTtsSettingsClearsSkipParenthesesKey() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ttssettings2_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let database = try YuNianDatabase(databaseURL: tmpDir.appendingPathComponent("yunian_database"))
        let repo = ApiConfigRepository(database: database)

        var settings = TtsSettings()
        settings.skipParentheses = true
        try settings.save(to: repo)
        XCTAssertEqual(try repo.metaValue(forKey: TtsSettings.skipParenthesesKey), "1")

        settings.skipParentheses = false
        try settings.save(to: repo)
        XCTAssertNil(try repo.metaValue(forKey: TtsSettings.skipParenthesesKey))
    }


    // MARK: - MiMo 三种模型的请求体（第 258 轮，B6）

    /// 造一段带合法 WAV 魔数的字节。
    private func wavBytes(count: Int = 64) -> Data {
        var data = Data([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45])
        data.append(Data(repeating: 0, count: max(0, count - data.count)))
        return data
    }

    /// 造一段带 ID3 头的 MP3 字节。
    private func mp3Bytes() -> Data {
        Data([0x49, 0x44, 0x33, 0x03, 0, 0, 0, 0, 0, 0]) + Data(repeating: 0, count: 32)
    }

    func testMimoPayloadTTSUsesVoice() throws {
        let payload = try TtsClient.mimoPayload(
            model: "mimo-v2.5-tts", text: "你好", voice: "冰糖",
            voiceDesign: "", sample: nil, sampleMIME: nil
        )
        let audio = payload["audio"] as? [String: Any]
        XCTAssertEqual(audio?["voice"] as? String, "冰糖")
        XCTAssertEqual(audio?["format"] as? String, "wav")

        let messages = payload["messages"] as? [[String: String]]
        XCTAssertEqual(messages?.count, 2)
        XCTAssertEqual(messages?.first?["role"], "user")
        XCTAssertEqual(messages?.last?["role"], "assistant")
        XCTAssertEqual(messages?.last?["content"], "你好", "待朗读文本必须在 assistant 里")
    }

    func testMimoPayloadTTSDefaultsVoiceWhenEmpty() throws {
        let payload = try TtsClient.mimoPayload(
            model: "mimo-v2.5-tts", text: "你好", voice: "  ",
            voiceDesign: "", sample: nil, sampleMIME: nil
        )
        let audio = payload["audio"] as? [String: Any]
        XCTAssertEqual(audio?["voice"] as? String, "mimo_default")
    }

    /// voicedesign：音色描述放 user 消息，**不能**带 audio.voice
    /// （带了服务端会当成"预置音色"处理，设计描述被忽略）。
    func testMimoPayloadVoiceDesignPutsDescriptionInUserMessage() throws {
        let payload = try TtsClient.mimoPayload(
            model: "mimo-v2.5-tts-voicedesign", text: "你好", voice: "冰糖",
            voiceDesign: " 年轻女声，温柔一些，语速稍慢 ", sample: nil, sampleMIME: nil
        )
        let messages = payload["messages"] as? [[String: String]]
        XCTAssertEqual(messages?.first?["content"], "年轻女声，温柔一些，语速稍慢")
        XCTAssertEqual(messages?.last?["content"], "你好")

        let audio = payload["audio"] as? [String: Any]
        XCTAssertNil(audio?["voice"], "voicedesign 不能带 voice 字段")
        XCTAssertEqual(audio?["format"] as? String, "wav")
    }

    func testMimoPayloadVoiceDesignRequiresDescription() {
        XCTAssertThrowsError(
            try TtsClient.mimoPayload(
                model: "mimo-v2.5-tts-voicedesign", text: "你好", voice: "",
                voiceDesign: "   ", sample: nil, sampleMIME: nil
            )
        ) { error in
            XCTAssertEqual(error as? TtsClient.TtsError, .missingVoiceDesign)
        }
    }

    /// voiceclone：`audio.voice` 是 data URI，user 消息为空。
    func testMimoPayloadVoiceCloneUsesDataURI() throws {
        let sample = wavBytes()
        let payload = try TtsClient.mimoPayload(
            model: "mimo-v2.5-tts-voiceclone", text: "你好", voice: "",
            voiceDesign: "", sample: sample, sampleMIME: nil
        )
        let audio = payload["audio"] as? [String: Any]
        XCTAssertEqual(
            audio?["voice"] as? String,
            "data:audio/wav;base64," + sample.base64EncodedString()
        )
        let messages = payload["messages"] as? [[String: String]]
        XCTAssertEqual(messages?.first?["content"], "", "voiceclone 的 user 消息为空")
        XCTAssertEqual(messages?.last?["content"], "你好")
    }

    func testMimoPayloadVoiceCloneRequiresSample() {
        XCTAssertThrowsError(
            try TtsClient.mimoPayload(
                model: "mimo-v2.5-tts-voiceclone", text: "你好", voice: "",
                voiceDesign: "", sample: nil, sampleMIME: nil
            )
        ) { error in
            XCTAssertEqual(error as? TtsClient.TtsError, .missingVoiceSample)
        }
    }

    func testMimoPayloadVoiceCloneRejectsNonAudio() {
        XCTAssertThrowsError(
            try TtsClient.mimoPayload(
                model: "mimo-v2.5-tts-voiceclone", text: "你好", voice: "",
                voiceDesign: "", sample: Data("hello, not audio".utf8), sampleMIME: nil
            )
        ) { error in
            guard case .invalidVoiceSample = (error as? TtsClient.TtsError) else {
                return XCTFail("应报 invalidVoiceSample，实际：\(error)")
            }
        }
    }

    /// 官方限制：base64 后不得超过 10MB。8MB 原始字节 ≈ 10.7MB base64。
    func testMimoPayloadVoiceCloneRejectsOversize() {
        let big = wavBytes(count: 8 * 1024 * 1024)
        XCTAssertGreaterThan(big.count, 7_500_000, "构造的样本要足够大")
        XCTAssertThrowsError(
            try TtsClient.mimoPayload(
                model: "mimo-v2.5-tts-voiceclone", text: "你好", voice: "",
                voiceDesign: "", sample: big, sampleMIME: nil
            )
        ) { error in
            guard case .invalidVoiceSample = (error as? TtsClient.TtsError) else {
                return XCTFail("应报 invalidVoiceSample，实际：\(error)")
            }
        }
    }

    // MARK: - 参考音频魔数

    func testDetectVoiceSampleMIME() {
        XCTAssertEqual(TtsClient.detectVoiceSampleMIME(wavBytes()), "audio/wav")
        XCTAssertEqual(TtsClient.detectVoiceSampleMIME(mp3Bytes()), "audio/mpeg")
        XCTAssertEqual(TtsClient.detectVoiceSampleMIME(Data([0xFF, 0xFB, 0x90, 0x00])),
                       "audio/mpeg", "MP3 帧同步")
        XCTAssertNil(TtsClient.detectVoiceSampleMIME(Data("not audio".utf8)))
        XCTAssertNil(TtsClient.detectVoiceSampleMIME(Data()))
        XCTAssertNil(TtsClient.detectVoiceSampleMIME(Data([0x4F, 0x67, 0x67, 0x53])),
                     "Ogg 不在官方允许范围内")
    }

    func testValidateVoiceSample() throws {
        XCTAssertEqual(try TtsClient.validateVoiceSample(wavBytes()), "audio/wav")
        XCTAssertEqual(try TtsClient.validateVoiceSample(mp3Bytes()), "audio/mpeg")

        XCTAssertThrowsError(try TtsClient.validateVoiceSample(Data())) { error in
            XCTAssertEqual(error as? TtsClient.TtsError, .missingVoiceSample)
        }
        XCTAssertThrowsError(try TtsClient.validateVoiceSample(Data("abc".utf8))) { error in
            guard case .invalidVoiceSample = (error as? TtsClient.TtsError) else {
                return XCTFail("应报 invalidVoiceSample，实际：\(error)")
            }
        }
    }

    // MARK: - 新设置键的往返

    func testTtsSettingsPersistsVoiceDesignAndSample() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ttssettings3_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let database = try YuNianDatabase(
            databaseURL: tmpDir.appendingPathComponent("yunian_database")
        )
        let repo = ApiConfigRepository(database: database)

        var settings = TtsSettings()
        settings.voiceDesign = "低沉男声，语速慢"
        settings.voiceCloneSampleFileName = "voice_sample.wav"
        try settings.save(to: repo)

        let loaded = TtsSettings.load(from: repo)
        XCTAssertEqual(loaded.voiceDesign, "低沉男声，语速慢")
        XCTAssertEqual(loaded.voiceCloneSampleFileName, "voice_sample.wav")

        settings.voiceDesign = ""
        settings.voiceCloneSampleFileName = ""
        try settings.save(to: repo)
        let cleared = TtsSettings.load(from: repo)
        XCTAssertEqual(cleared.voiceDesign, "")
        XCTAssertEqual(cleared.voiceCloneSampleFileName, "")
    }

    // MARK: - E7 剩余：七键严格读取（FeatureRouteView 保存守卫）

    /// 临时库 + 仓储（与 FeatureRouteTests 的造法一致）。
    private func makeConfigRepo() throws -> (ApiConfigRepository, YuNianDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ttsstrict_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        return (ApiConfigRepository(database: database), database, dir)
    }

    /// 键不存在 = 没配过 = 默认值，属于**正常成功**。
    func testStrictTtsLoadTreatsMissingKeysAsDefaults() throws {
        let (repo, _, dir) = try makeConfigRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        let loaded = try TtsSettingsStrictLoader.load(from: repo).get()
        XCTAssertEqual(loaded, TtsSettings(), "空库应得到与 load 相同的默认值")
    }

    /// 七个键都读得出来时，结果与 `TtsSettings.load` 完全一致。
    func testStrictTtsLoadReadsAllSevenKeys() throws {
        let (repo, _, dir) = try makeConfigRepo()
        defer { try? FileManager.default.removeItem(at: dir) }

        var settings = TtsSettings()
        settings.voice = "冰糖"
        settings.proto = .mimo
        settings.format = .wav
        settings.skipParentheses = true
        settings.autoRead = true
        settings.voiceDesign = "年轻女声，语速稍慢"
        settings.voiceCloneSampleFileName = "voice_sample.wav"
        try settings.save(to: repo)

        XCTAssertEqual(try TtsSettingsStrictLoader.load(from: repo).get(), settings)
        XCTAssertEqual(try TtsSettingsStrictLoader.load(from: repo).get(),
                       TtsSettings.load(from: repo), "正常路径与旧 load 行为一致")
    }

    /// 协议值无法解析 → 失败（旧 `load` 会静默用 `.auto`，正是要堵的口子）。
    func testStrictTtsLoadRejectsUnparseableProtocol() throws {
        let (repo, _, dir) = try makeConfigRepo()
        defer { try? FileManager.default.removeItem(at: dir) }
        try repo.setMetaValue("bogus-proto", forKey: TtsSettings.protocolKey)

        do {
            _ = try TtsSettingsStrictLoader.load(from: repo).get()
            XCTFail("无法解析的协议值必须算读取失败")
        } catch {
            XCTAssertEqual(error as? TtsSettingsLoadError,
                           .invalidValue(key: TtsSettings.protocolKey, value: "bogus-proto"))
        }
    }

    /// 格式值无法解析 → 失败。
    func testStrictTtsLoadRejectsUnparseableFormat() throws {
        let (repo, _, dir) = try makeConfigRepo()
        defer { try? FileManager.default.removeItem(at: dir) }
        try repo.setMetaValue("ogg", forKey: TtsSettings.formatKey)

        do {
            _ = try TtsSettingsStrictLoader.load(from: repo).get()
            XCTFail("无法解析的音频格式必须算读取失败")
        } catch {
            XCTAssertEqual(error as? TtsSettingsLoadError,
                           .invalidValue(key: TtsSettings.formatKey, value: "ogg"))
        }
    }

    /// 读库本身失败 → 失败（不是"全部按默认值"）。
    func testStrictTtsLoadReportsUnreadableDatabase() throws {
        let (repo, database, dir) = try makeConfigRepo()
        defer { try? FileManager.default.removeItem(at: dir) }
        // 模拟读失败：让 app_meta 表消失。
        try database.pool.write { db in
            try db.execute(sql: "DROP TABLE app_meta")
        }

        do {
            _ = try TtsSettingsStrictLoader.load(from: repo).get()
            XCTFail("读库失败必须算读取失败，否则界面会拿默认值整包覆盖")
        } catch {
            guard case .unreadable = (error as? TtsSettingsLoadError) else {
                return XCTFail("应报 unreadable，实际：\(error)")
            }
        }
    }

    /// 失败说明要是人能读懂的（界面直接展示它），且**不能**带数据库原文 /
    /// 原始脏值 —— 那些只写日志。
    func testStrictTtsLoadErrorMessagesAreReadable() {
        let invalidProtocol = TtsSettingsLoadError.invalidValue(
            key: TtsSettings.protocolKey, value: "bogus")
        XCTAssertEqual(invalidProtocol.message,
                       "朗读设置项「接口协议」无法识别，已跳过保存，原配置未改动")
        XCTAssertFalse(invalidProtocol.message.contains("bogus"),
                       "原始脏值不该出现在界面文案里")
        XCTAssertTrue(invalidProtocol.logDescription.contains("bogus"))

        XCTAssertEqual(
            TtsSettingsLoadError.invalidValue(key: TtsSettings.formatKey, value: "ogg").message,
            "朗读设置项「音频格式」无法识别，已跳过保存，原配置未改动"
        )

        let unreadable = TtsSettingsLoadError.unreadable("no such table: app_meta")
        XCTAssertEqual(unreadable.message,
                       "朗读设置读取失败，已跳过保存，原配置未改动")
        XCTAssertFalse(unreadable.message.contains("no such table: app_meta"),
                       "DB 原文只能进日志，不能上界面")
        XCTAssertTrue(unreadable.logDescription.contains("no such table: app_meta"))
    }

}
