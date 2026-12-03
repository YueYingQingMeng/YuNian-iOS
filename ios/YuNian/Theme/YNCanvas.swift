import SwiftUI

/// 全屏画布（第 260 轮：改为系统背景色）。
///
/// ## 为什么重写
/// 旧版是「暖夜」：黄昏渐变 + 双光源 + 颗粒。那套东西与 iOS 系统控件
/// 并置时会露馅 —— 系统列表、导航栏、搜索框都用 `systemGroupedBackground`，
/// 而自绘渐变与光源在它们下面，观感是"贴了一张壁纸"。
///
/// 系统 App（信息、设置、通讯录）**没有画布**：底色就是
/// `systemGroupedBackground`，层次靠 `secondarySystemGroupedBackground`
/// 的卡片差。这才是 iOS 的样子。
///
/// ## 保留的接口
/// 调用点很多（`YNCanvas()` 遍布各页），所以类型与用法保持不变，
/// 只是内部改成系统背景色。
struct YNCanvas: View {
    var body: some View {
        // 分组列表页用 systemGroupedBackground；系统会在浅/深色下自动切换。
        Color(uiColor: .systemGroupedBackground)
            .ignoresSafeArea()
    }
}
