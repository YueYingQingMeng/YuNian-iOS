import SwiftUI
import UIKit

/// 群聊里的表情气泡。
///
/// # 为什么单独一个视图
///
/// 单聊的表情在 `ChatView` 里靠 `ChatViewModel.stickerImages` 预解析整屏，
/// 群聊页没有那个 view model —— 也不该为了一个表情把那一整套搬过来。
/// 这里按需加载：`LazyVStack` 只构造可见行，`task` 也只对可见行跑。
///
/// # 失败必须说出来
/// 表情有三种失败：库里没这条、文件丢了、id 对不上。一个沉默的占位符
/// 会把三件事混成"表情坏了"，而这三种的修法完全不同
/// （重新导入 / 重新导入 / 备份恢复导致的 id 变化）。所以原因直接写在气泡里。
struct GroupStickerBubble: View {

    let entryId: Int64
    let database: YuNianDatabase?
    let colors: YNTheme.Palette
    let isUser: Bool

    @State private var image: UIImage?
    @State private var failure: String?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 132, maxHeight: 132)
                    .accessibilityLabel("表情")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Label("表情", systemImage: "face.smiling")
                        .font(.body)
                        .foregroundStyle(isUser ? colors.onAccent : colors.textPrimary)
                    if let failure {
                        Text(failure)
                            .font(.caption2)
                            .foregroundStyle(colors.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .task(id: entryId) { load() }
    }

    private func load() {
        guard let model = StickerBubbleModel(entryId: entryId, database: database) else {
            failure = "表情库里没有这一条（可能已被删除）"
            return
        }
        guard let loaded = model.image else {
            failure = "表情文件不在本地（多半没导入）"
            return
        }
        image = loaded
        failure = nil
    }
}

/// 群聊里的图片气泡。
///
/// 数据来源是 `message_bodies.linkString`（文件名或历史绝对路径），
/// 与单聊的装载路径共用 `AppPaths.attachmentURL(forLink:)` ——
/// 两处各写一份解析的话，"部分图片能看、部分看不到"这种问题会查很久。
struct GroupImageBubble: View {

    let link: String
    let caption: String
    let colors: YNTheme.Palette
    let isUser: Bool
    /// 点开全屏。传原始字节而不是 `UIImage`：保存时要原图，重编码会掉质量。
    let onTap: (Data) -> Void

    @State private var data: Data?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image, let data {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: YNTheme.Radius.bubbleImage,
                                                style: .continuous))
                    .onTapGesture { onTap(data) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(caption == MessageProtocol.imageFallbackText
                                        ? "图片" : "图片，\(caption)")
                    .accessibilityHint("点按全屏查看")
            } else {
                // 文件读不到时**保留配文**：至少还知道这里曾有张图、旁边写了什么。
                VStack(alignment: .leading, spacing: 2) {
                    Text(caption)
                        .font(.body)
                        .foregroundStyle(isUser ? colors.onAccent : colors.textPrimary)
                    Text("图片文件不在这台设备上（iCloud 未下载或被清理）")
                        .font(.caption2)
                        .foregroundStyle(colors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: link) { load() }
    }

    private func load() {
        guard let url = AppPaths.attachmentURL(forLink: link) else {
            return
        }
        guard let raw = try? Data(contentsOf: url), let loaded = UIImage(data: raw) else {
            return
        }
        data = raw
        image = loaded
    }
}
