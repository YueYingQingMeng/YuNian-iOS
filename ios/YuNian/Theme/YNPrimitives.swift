import SwiftUI

/// 视觉原语（第 260 轮：全面改为系统组件做法）。
///
/// ## 这一版的原则
/// **能用系统组件就不自绘**。iOS 的"质感"来自系统本身：列表的惯性滚动、
/// 分隔线、材质、动态字体 —— 自绘永远追不上，还容易在系统底色上显脏。
///
/// 因此：
/// - 页头用系统 `.largeTitle`（自绘版在真机上会裁字）
/// - 头像用系统圆形（无光晕）
/// - 空态用大号 SF Symbol + hierarchical 渲染
/// - 内容面靠 `systemGroupedBackground` 与卡片色差分层次，不靠投影
/// - 行内状态标签用 `.quaternary` 填充 + 4pt 圆角，不用胶囊
///
/// ⚠️ 仍需遵守 `DESIGN.md` 的反模式清单：
/// 描边与投影互斥、不用侧边色条、不做渐变文字。

// MARK: - 页头（已废弃 → 用系统大标题）

// ⚠️ 第 222 轮第二次修正：原先这里有一个自绘的 `YNPageHeader`
// （34pt 大标题 + 右侧计数 + 副标题）。真机上它**把标题的第一个字裁掉了**，
// 右侧计数也被切到屏幕外 —— 我按"整行比屏幕宽"的假设改过一轮（中间列 maxWidth +
// 去掉 fixedSize），**没有修好**。
//
// 既然自绘几何在这台设备上不可靠，三个页签统一改用**系统 `.largeTitle`**：
// 量级一样（34pt 粗体），几何由系统保证；计数改放工具栏尾部。
// 这里刻意**不保留**这个原语 —— 留着一个已被证明会出错的组件，
// 下一个人还会再踩一次（"删掉而不是注释掉"）。

// MARK: - 卡片

/// 内容面容器。
///
/// ⚠️ **只加投影，不加描边** —— `DESIGN.md` 反模式 7 明写
/// "1px 描边 + 大范围软投影同时出现"是幽灵卡片。
/// 需要更强的分层时就换 `surfaceElevated`，不要加第二层阴影。
struct YNCard<Content: View>: View {
    var padding: CGFloat = YNTheme.Space.xl
    var elevated: Bool = false
    var radius: CGFloat = YNTheme.Radius.container
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = YNTheme.palette(scheme)
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(c.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .ynElevation(elevated ? YNTheme.Elevation.raised : YNTheme.Elevation.card)
    }
}

// MARK: - 头像

/// 头像（第 260 轮：改为系统圆形头像，去掉光晕）。
///
/// ## 为什么去掉光晕
/// 旧版是「圆角方形 + 径向光晕」，属于自造装饰。iOS 的「信息」「通讯录」
/// 一律用**圆形头像**，没有光晕 —— 未读靠行内蓝点表达，不靠头像发光。
/// 光晕在系统底色上还会显得脏（径向渐变与 `systemGroupedBackground` 混色）。
///
/// 保留类型名与参数（`unread` 保留但不再影响外观），避免大范围改调用点。
struct YNAvatarHalo: View {
    let avatarURL: String?
    let name: String
    var size: CGFloat = 52
    /// 保留参数（调用点很多）；圆形头像不再用它改变外观。
    var unread: Bool = false

    var body: some View {
        CompanionAvatar(avatarURL: avatarURL, name: name, size: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - 空态

/// 空态：**必须有出路**（`DESIGN.md` 反模式 12：无出路的空态是反模式）。
///
/// `actions` 为空时它仍然可用，但调用点应当问自己"用户在这一屏想干什么"。
struct YNEmptyState<Actions: View>: View {
    let icon: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = YNTheme.palette(scheme)
        VStack(spacing: YNTheme.Space.md) {
            // 系统空态的做法：大号 SF Symbol + 分层渲染（hierarchical），
            // 不用径向渐变光晕 —— 那在系统底色上会显脏。
            Image(systemName: icon)
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(c.textTertiary)
                .symbolRenderingMode(.hierarchical)
                .padding(.bottom, 4)

            VStack(spacing: YNTheme.Space.xs) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(c.textPrimary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(c.textSecondary)
                    .multilineTextAlignment(.center)
                    // 一行中文 ≤ 42 字（DESIGN.md §5）
                    .frame(maxWidth: 300)
            }

            actions()
                .padding(.top, YNTheme.Space.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, YNTheme.Space.section)
    }
}

extension YNEmptyState where Actions == EmptyView {
    init(icon: String, title: String, message: String) {
        self.init(icon: icon, title: title, message: message) { EmptyView() }
    }
}
