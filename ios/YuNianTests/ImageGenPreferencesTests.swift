import XCTest

@testable import YuNian

/// 生图设置的「开关判定 + 参数合并」纯逻辑。
///
/// 锁的是本次修复的死链：设置页保存 → `ImageGenStore.load()` 能感知 → 协调器可用。
/// 这里不碰数据库，只验证合并规则本身：
/// · 没保存过 = 关闭（绝不默认开启）；
/// · 保存了但线路解析不出模型 = 不可用；
/// · 尺寸 / 张数的缺省与上限；
/// · 触发策略（概率等）原样保留。
final class ImageGenPreferencesTests: XCTestCase {

    // MARK: - 未配置 = 明确不可用

    /// 缺 `image_gen.enabled`、或值不是显式真值 → nil。
    /// 这一条对应「装了 App 不会默认开始生图」。
    func testMissingOrFalsyEnabledMarkerMeansNotConfigured() {
        for raw in [nil, "", "0", "false", "yes", " " ] as [String?] {
            XCTAssertNil(
                ImageGenPreferences.makeGlobal(
                    enabledRaw: raw,
                    effectiveModel: "dall-e-3",
                    sizeRaw: nil,
                    countRaw: nil),
                "enabledRaw=\(String(describing: raw)) 不应被视为已配置")
        }
    }

    /// 开关开着但线路解析不出模型（没绑渠道 / 渠道模型为空）→ nil。
    /// 发一个 `"model": ""` 的请求只会换来服务端 400，不如提前判为不可用。
    func testEnabledButEmptyModelMeansNotConfigured() {
        for model in [nil, "", "   \n" ] as [String?] {
            XCTAssertNil(
                ImageGenPreferences.makeGlobal(
                    enabledRaw: "1",
                    effectiveModel: model,
                    sizeRaw: "1024x1024",
                    countRaw: "1"),
                "模型为空时不应放行")
        }
    }

    // MARK: - 参数合并

    /// 保存过一次后：模型去空白、尺寸缺省、张数收敛，触发策略保持不变。
    func testMakeGlobalMergesSettingsAndKeepsPolicy() {
        var base = ImageGenTrigger.GlobalConfig()
        base.probability = 35
        base.cooldownMinutes = 7

        let g = ImageGenPreferences.makeGlobal(
            enabledRaw: "1",
            effectiveModel: "  flux-schnell ",
            sizeRaw: "",
            countRaw: "9",
            base: base)

        XCTAssertEqual(g?.enabled, true)
        XCTAssertEqual(g?.model, "flux-schnell", "模型名要去掉首尾空白")
        XCTAssertEqual(g?.size, ImageGenPreferences.defaultSize, "缺省尺寸应回落 1024x1024")
        XCTAssertEqual(g?.count, ImageGenClient.maxImagesPerRequest, "超过上限应收敛到 4")
        XCTAssertEqual(g?.probability, 35, "触发策略应原样保留")
        XCTAssertEqual(g?.cooldownMinutes, 7, "触发策略应原样保留")
    }

    // MARK: - 归一细节

    /// 开关只认显式真值（大小写/空白不敏感）；张数下限 1、非法值回落 1。
    ///
    /// 顺带锁存储契约：模型键必须与 `FeaturePurpose.image` 的覆盖键一致，
    /// 否则「设置页写一处、协调器读另一处」的死链会重新出现。
    func testEnabledAndNormalizersAreStrict() {
        XCTAssertTrue(ImageGenPreferences.isEnabled("1"))
        XCTAssertTrue(ImageGenPreferences.isEnabled(" TRUE \n"))
        XCTAssertFalse(ImageGenPreferences.isEnabled("on"))

        XCTAssertEqual(ImageGenPreferences.normalizeSize(" 512x512 "), "512x512")
        XCTAssertEqual(ImageGenPreferences.normalizeSize(nil), ImageGenPreferences.defaultSize)

        XCTAssertEqual(ImageGenPreferences.normalizeCount("0"), 1)
        XCTAssertEqual(ImageGenPreferences.normalizeCount("-3"), 1)
        XCTAssertEqual(ImageGenPreferences.normalizeCount("abc"), 1)
        XCTAssertEqual(ImageGenPreferences.normalizeCount("2"), 2)
        XCTAssertEqual(ImageGenPreferences.normalizeCount("99"), ImageGenClient.maxImagesPerRequest)

        XCTAssertEqual(
            "feature_route.\(FeaturePurpose.image.rawValue).model",
            FeaturePurpose.image.modelKey)
        XCTAssertNotEqual(ImageGenPreferences.Key.enabled, FeaturePurpose.image.metaKey,
                          "开关与渠道绑定是两个键，不能互相顶替")
    }
}
