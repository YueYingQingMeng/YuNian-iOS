import WidgetKit
import SwiftUI
import ActivityKit

/// 灵动岛与锁屏的呈现。
///
/// ## 设计依据
/// - **`APPLE-DESIGN-CONSTRAINTS.md` M1**：内容层禁止 `.glassEffect`。
///   灵动岛本身由系统提供材质，这里**只放文字与图标**，不自绘玻璃。
/// - 紧凑态（灵动岛展开前）空间极小，只能放图标 + 极短文字；
///   展开态才显示角色名与阶段。
/// - **不显示流式正文**：它每几毫秒就变，频繁更新 Live Activity 会耗电且
///   被系统限流。只显示"正在生成"与字数，是**有意义且低开销**的信号。
struct ChatGenerationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChatGenerationAttributes.self) { context in
            // ── 锁屏 / 通知中心 ──────────────────────────────
            lockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.35))
                .activitySystemActionForegroundColor(.white)

        } dynamicIsland: { context in
            DynamicIsland {
                // ── 展开态 ──────────────────────────────────
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "ellipsis.bubble")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.companionName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(phaseText(context.state))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text(characterText(context.state))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }

            } compactLeading: {
                // ── 紧凑态：左侧图标 ────────────────────────
                Image(systemName: context.state.phase == .typing
                      ? "ellipsis.bubble" : "text.bubble")
                    .foregroundStyle(.tint)

            } compactTrailing: {
                // ── 紧凑态：右侧字数（极小空间，只放数字）──
                Text("\(context.state.generatedCharacters)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

            } minimal: {
                // ── 极小态（同时有多个 Live Activity）──
                Image(systemName: "ellipsis.bubble")
                    .foregroundStyle(.tint)
            }
            .keylineTint(.accentColor)
        }
    }

    // MARK: - 锁屏视图

    @ViewBuilder
    private func lockScreenView(context: ActivityViewContext<ChatGenerationAttributes>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: context.state.phase == .typing
                  ? "ellipsis.bubble" : "text.bubble")
                .font(.title2)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(context.attributes.companionName)
                    .font(.headline)
                    .lineLimit(1)
                Text(phaseText(context.state))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if context.state.phase == .streaming {
                Text(characterText(context.state))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }

    // MARK: - 文案

    private func phaseText(_ state: ChatGenerationAttributes.ContentState) -> String {
        switch state.phase {
        case .typing: return "正在输入…"
        case .streaming: return "正在回复…"
        }
    }

    private func characterText(_ state: ChatGenerationAttributes.ContentState) -> String {
        "\(state.generatedCharacters) 字"
    }
}
