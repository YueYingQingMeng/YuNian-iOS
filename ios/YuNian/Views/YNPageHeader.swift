import SwiftUI

/// 页面头：副标题 + 大标题。借 Aru 的页面骨架（第 270 轮）。
///
/// # 它解决什么
///
/// Aru 的每个二级页顶上都有两行：**小字副标题 + 大字标题**。
///
/// ```
/// 协作者
/// 主题
/// ```
///
/// 副标题说的是「这是谁的设置 / 从哪进来的」，大标题才是这一页的名字。
/// 予念之前只有 `navigationTitle` —— 系统会把标题塞进导航栏中间的小字里，
/// 页面上方没有任何层级，读起来像"功能列表"而不是"设置项"。
///
/// # 为什么不自己画大标题进导航栏
///
/// 第 222 轮踩过一次：自绘的 `YNPageHeader` 放进 `List` 的页头后，
/// 真机上**标题被切掉第一个字**、右侧计数被切到屏幕外。
/// 原因是 `Spacer + fixedSize` 叠加让整行超宽、被居中后两侧裁掉。
///
/// 所以这里**只作为内容区的第一行**，不接管导航栏 ——
/// 宽度由父容器决定，不存在"整行超宽"的可能。
/// 页面仍然用 `.navigationBarTitleDisplayMode(.inline)` 保留返回按钮。
struct YNPageHeader: View {

    /// 小字副标题。`nil` = 不显示这一行。
    let kicker: String?
    let title: String
    /// 可选的一句话说明（灰、正文下方）。
    var subtitle: String?

    @Environment(\.colorScheme) private var scheme

    init(kicker: String?, title: String, subtitle: String? = nil) {
        self.kicker = kicker
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        let c = YNTheme.palette(scheme)
        VStack(alignment: .leading, spacing: 3) {
            if let kicker, !kicker.isEmpty {
                Text(kicker)
                    .font(.footnote)
                    .foregroundStyle(c.textSecondary)
            }
            Text(title)
                // 第 282 轮：细体。Aru 的大标题是 thin —— 粗体大标题配细正文
                // 会让整页头重脚轻。
                .font(.largeTitle.weight(.light))
                .foregroundStyle(c.textPrimary)
                // 一行就够 —— 标题不该换行。换行说明它太长，去改文案。
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(c.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
