import SwiftUI
import UIKit

/// 予念 iOS · 设计 token（第 260 轮：改为**系统语义色**）
///
/// ## 为什么重写
/// 旧版 `Palette` 是一套**自造色板**（暖夜紫罗兰 + 蜜琥珀 + 双光源画布），
/// 与 iOS 系统控件放在一起会打架：系统搜索框、TabView、Sheet 用的是
/// `systemBackground` / `label` / `separator`，而列表与卡片用自造色 ——
/// 两套颜色系统并置，观感就是"不像 iOS"。
///
/// 现在**全部映射到系统语义色**：浅色与深色由系统自动切换，无需维护两套值；
/// 辅助功能（增强对比度、降低透明度）也由系统处理。
///
/// ## 唯一保留的自定义
/// `accent`（品牌紫罗兰）—— 只用于可点元素、选中态、主按钮。
/// 这是 iOS 允许且常见的做法（App 有自己的 tint）。
///
/// ## 依据
/// `ios/APPLE-HIG-DATA.md`（从 developer.apple.com 抓取的官方数据）。
enum YNTheme {

    // MARK: - 语义色

    /// 系统语义色包装。
    ///
    /// 用 `Color(uiColor:)` 而不是硬编码 hex：系统会在浅/深色、
    /// 增强对比度、降低透明度时自动给出正确的值。
    struct Palette {
        let background: Color
        let backgroundElevated: Color

        let surface: Color
        let surfaceElevated: Color
        let separator: Color

        let textPrimary: Color
        let textSecondary: Color
        let textTertiary: Color

        let accent: Color
        let onAccent: Color
        let accentSoft: Color
        /// 第二强调 —— 保留 API 以免大范围改动，但**等于 accent**。
        ///
        /// 旧版用蜜琥珀承担"情感与注意"，那是自造色板的一部分。
        /// 系统 App 不会有第二个强调色；未读/提醒用系统角标（红）表达。
        let warm: Color
        let warmSoft: Color

        let success: Color
        let warning: Color
        let danger: Color

        /// 画布渐变的两端（第 282 轮）。
        ///
        /// 第 260 轮把画布改成了**纯** `systemGroupedBackground`，
        /// 理由是"系统 App 没有画布"。但那一步走过头了：纯灰底 + 灰头像 +
        /// 满屏分隔线，整屏没有一个"面"是亮的，观感是灰、闷、像未完成的工程。
        /// Aru 的画布是柔和渐晕（`12-视觉参照.md` §3），我们用自己的冷紫调做同一种
        /// **质感** —— 不照搬它的暖米色。
        let canvasTop: Color
        let canvasBottom: Color

        /// 用户气泡底色。
        ///
        /// 从品牌紫改成**深色中性**：满屏紫色气泡太吵，而"用户=深、助手=浅"
        /// 是聊天软件一眼能读懂的对比。品牌紫退回它该在的地方 —— 可点元素。
        let userBubble: Color

        /// 画布光源 —— 保留 API，新设计里不再有。
        let canvasGlow: Color
        let canvasGlowWarm: Color
    }

    /// 深色（值来自系统动态色，浅深自动切换）。
    static var dark: Palette { systemPalette }
    /// 浅色（同上）。
    static var light: Palette { systemPalette }

    /// 系统语义色解析结果。
    ///
    /// ⚠️ 逐项赋值而不是一次性构造：成员一多，单表达式会让
    /// Swift 类型检查超时（"unable to type-check in reasonable time"）。
    static var systemPalette: Palette {
        let accent = brandAccent
        let groupedBG = Color(uiColor: .systemGroupedBackground)
        let secondaryGrouped = Color(uiColor: .secondarySystemGroupedBackground)
        let tertiaryGrouped = Color(uiColor: .tertiarySystemGroupedBackground)
        let sep = Color(uiColor: .separator)
        let primary = Color(uiColor: .label)
        let secondary = Color(uiColor: .secondaryLabel)
        let tertiary = Color(uiColor: .tertiaryLabel)
        let soft = accent.opacity(0.12)

        return Palette(
            background: groupedBG,
            backgroundElevated: secondaryGrouped,
            surface: secondaryGrouped,
            surfaceElevated: tertiaryGrouped,
            separator: sep,
            textPrimary: primary,
            textSecondary: secondary,
            textTertiary: tertiary,
            accent: accent,
            onAccent: .white,
            accentSoft: soft,
            warm: accent,
            warmSoft: soft,
            success: Color(uiColor: .systemGreen),
            warning: Color(uiColor: .systemOrange),
            danger: Color(uiColor: .systemRed),
            canvasTop: canvasTopColor,
            canvasBottom: canvasBottomColor,
            userBubble: userBubbleColor,
            canvasGlow: .clear,
            canvasGlowWarm: .clear
        )
    }

    /// 画布上端：比系统分组底**亮一档**的冷紫白。
    static let canvasTopColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.075, green: 0.070, blue: 0.100, alpha: 1)   // #13121A
            : UIColor(red: 0.925, green: 0.910, blue: 0.969, alpha: 1)   // #ECE8F7
    })

    /// 画布下端：更接近白，页面越往下越亮（内容重心在下）。
    static let canvasBottomColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.043, green: 0.040, blue: 0.060, alpha: 1)   // #0B0A0F
            : UIColor(red: 0.961, green: 0.949, blue: 0.984, alpha: 1)   // #F5F2FB
    })

    /// 用户气泡：深色中性（带一点紫，和品牌色同族但不抢戏）。
    static let userBubbleColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.400, green: 0.370, blue: 0.500, alpha: 1)   // #665E80
            : UIColor(red: 0.200, green: 0.180, blue: 0.245, alpha: 1)   // #332E3E
    })

    /// 品牌色 —— 唯一自定义色。
    ///
    /// iOS 允许 App 有自己的 tint。深色下提亮一档，否则同一饱和度在深底上发暗。
    static let brandAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.66, green: 0.55, blue: 0.98, alpha: 1)  // #A98CFA
            : UIColor(red: 0.49, green: 0.36, blue: 0.90, alpha: 1)  // #7C5CE6
    })

    /// 按 colorScheme 取 palette。
    ///
    /// 参数保留（调用点很多），但**不再使用** —— 系统动态色自己会适配。
    static func palette(_ scheme: ColorScheme) -> Palette { systemPalette }

    // MARK: - 间距（4pt 基网）

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        /// 页面左右边距
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 28
        static let section: CGFloat = 40
    }

    // MARK: - 圆角
    //
    // 数值取自 iOS 27 UI Kit 的组件规格：卡片 10、按钮 12、
    // 气泡 18、输入框 20、Sheet 10。

    enum Radius {
        /// 最外层容器（卡片、弹层）
        static let container: CGFloat = 10
        /// 容器内元素（同心：外径 − 内边距，下限 6）
        static func inner(container: CGFloat = container, inset: CGFloat) -> CGFloat {
            max(container - inset, 6)
        }

        /// 气泡主体圆角
        static let bubble: CGFloat = 18
        /// 气泡"尾巴"那一角的圆角（同组只有最后一条收窄）
        static let bubbleTail: CGFloat = 5
        /// 气泡内的图片圆角
        static let bubbleImage: CGFloat = 14
        /// 内联提示 / 思考过程块
        static let notice: CGFloat = 12
        /// 输入框圆角
        static let composer: CGFloat = 20
        /// 主按钮
        static let button: CGFloat = 12
        /// 搜索框
        static let search: CGFloat = 10
    }

    // MARK: - 字体
    //
    // 全部用语义字号（HIG：iOS 正文 17pt，最小 11pt；禁止 Light/Thin）。

    enum TextStyle {
        static let largeTitle = Font.largeTitle.weight(.bold)
        static let title = Font.title2.weight(.semibold)
        static let headline = Font.headline
        static let body = Font.body
        static let callout = Font.callout
        static let subheadline = Font.subheadline
        static let footnote = Font.footnote
        static let caption = Font.caption
        /// Tab 标签 —— 系统语义字号，不写死
        static let tabLabel = Font.caption2.weight(.medium)
        /// 等宽数字（时间、计数）—— 避免数字跳动
        static func monoNumber(_ base: Font) -> Font { base.monospacedDigit() }
    }

    // MARK: - 无障碍

    /// **A1**：`Reduce Transparency` 为真时，半透明背景必须变不透明。
    static func adaptiveAlpha(_ alpha: Double, reduceTransparency: Bool) -> Double {
        reduceTransparency ? 1.0 : alpha
    }
}

// MARK: - 显示级字号

extension YNTheme {
    enum Display {
        /// HIG Large Title = 34pt
        static let hero = Font.system(size: 34, weight: .bold)
        static let heroSmall = Font.system(size: 28, weight: .bold)
        static let section = Font.system(size: 20, weight: .semibold)
        /// 大字号必须**收紧**字距，否则中文会散开
        static let heroTracking: CGFloat = -0.6
        static let sectionTracking: CGFloat = -0.2
    }
}

// MARK: - 阴影

/// ⚠️ 遵守反模式：**描边与投影不同时出现**。
///
/// 系统 App 几乎不用自定义投影 —— 分层靠 `systemGroupedBackground`
/// 与 `secondarySystemGroupedBackground` 的色差。这里保留极轻的一档，
/// 只给"浮在内容之上"的元素（如输入栏）。
extension YNTheme {
    enum Elevation {
        struct Spec {
            let color: Color
            let radius: CGFloat
            let y: CGFloat
        }

        /// 内容面：系统列表本身不投影，这里给 0 效果（保留 API）
        static let card = Spec(color: .clear, radius: 0, y: 0)
        /// 悬浮块：极轻
        static let raised = Spec(color: .black.opacity(0.08), radius: 8, y: 2)
        static func glow(_ color: Color, radius: CGFloat = 12) -> Spec {
            Spec(color: .clear, radius: 0, y: 0)
        }
    }
}

// MARK: - 动效

extension YNTheme {
    enum Motion {
        /// iOS 系统动画节奏
        static let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)
        static let quick = Animation.easeOut(duration: 0.25)

        /// 列表逐个入场的延迟。
        ///
        /// ⚠️ 只给**首屏第一组**用；上限写死 0.24s。
        static func entryDelay(_ index: Int, step: Double = 0.03, cap: Double = 0.24) -> Double {
            min(Double(index) * step, cap)
        }
    }
}

extension View {
    /// 套一层高度（与描边互斥）。
    func ynElevation(_ spec: YNTheme.Elevation.Spec) -> some View {
        shadow(color: spec.color, radius: spec.radius, y: spec.y)
    }
}

// MARK: - Color(hex:)

extension Color {
    /// 由 `0xRRGGBB` 构造（不含 alpha；需要透明处用 `.opacity`）。
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}
