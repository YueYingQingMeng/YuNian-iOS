import WidgetKit
import SwiftUI

/// Live Activity 的 Widget Bundle 入口。
///
/// ⚠️ 一个 extension 里若同时有 Widget 与 Live Activity，必须用
/// `@main struct ... : WidgetBundle` 把它们登记在一起 —— 直接给
/// `Widget` 标 `@main` 会让 Live Activity 不显示（且**不报错**）。
@main
struct YuNianLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        ChatGenerationLiveActivity()
    }
}
