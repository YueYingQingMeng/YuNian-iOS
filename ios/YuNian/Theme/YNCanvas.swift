import SwiftUI

/// 全屏画布（第 282 轮：从纯灰底改成**柔和渐变**）。
///
/// ## 为什么又改回来
///
/// 第 260 轮把画布改成了纯 `systemGroupedBackground`，理由是
/// "系统 App 没有画布"。那一步走过头了：
///
/// 纯灰底 + 灰色字母头像 + 满屏分隔线，整屏没有一个"面"是亮的，
/// 观感是灰、闷、像没做完的工程 —— 用户原话是"丑得离谱"。
///
/// Aru 的画布是**柔和渐晕**（`12-视觉参照.md` §3：不是纯色、不是纯黑），
/// 我们用自己的冷紫调做同一种质感：**不照搬它的暖米色配色**，
/// 只借"上端略带色、下端接近白"这个层次关系。
///
/// ## 为什么这次不会和系统控件打架
///
/// 第 260 轮真正的问题不是"有渐变"，是**自造色板**与系统语义色两套颜色并置。
/// 这里的两个端点都是极低饱和的近白 / 近黑；列表卡片、气泡、导航栏仍用系统色 ——
/// 它们浮在一张很淡的纸上，而不是浮在一张彩色壁纸上。
///
/// ## 保留的接口
/// 调用点很多（`YNCanvas()` 遍布各页），类型与用法不变。
struct YNCanvas: View {

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = YNTheme.palette(scheme)
        LinearGradient(colors: [c.canvasTop, c.canvasBottom],
                       startPoint: .top,
                       endPoint: .bottom)
            .ignoresSafeArea()
    }
}
