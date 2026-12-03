import SwiftUI

/// 表情选择器 —— 用户主动发表情（第 262 轮补的缺口）。
///
/// ## 为什么必须有它
/// `ChatSession.sendSticker` 早就实现了，但**没有任何 UI 调用它** ——
/// 也就是说 AI 能发表情、用户不能。表情库只能浏览，这显然不对：
/// 表情是双向的交流方式。
///
/// ## 为什么放在 sheet 而不是输入栏面板
/// 聊天页的输入栏空间紧张（附件、语音、发送三个按钮已经占了）。
/// 表情是低频操作，用 sheet 更合适，也避免输入栏继续膨胀。
struct StickerPickerView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    /// 选中后回调（由聊天页执行发送）。
    var onPick: (StickerLibraryRepository.Entry) -> Void

    @State private var entries: [StickerLibraryRepository.Entry] = []
    @State private var error: String?

    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 12)]

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    ContentUnavailableView("读取失败", systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                } else if entries.isEmpty {
                    ContentUnavailableView(
                        "还没有表情",
                        systemImage: "face.smiling",
                        description: Text("去「我 → 表情库」导入一些吧")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(entries) { entry in
                                Button {
                                    onPick(entry)
                                    dismiss()
                                } label: {
                                    StickerCell(entry: entry)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("表情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        guard let database = environment.database else {
            error = "数据库尚未就绪"
            return
        }
        do {
            entries = try StickerLibraryRepository(database: database).entries()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 单元格

private struct StickerCell: View {
    let entry: StickerLibraryRepository.Entry
    @Environment(\.colorScheme) private var scheme

    private var image: UIImage? {
        guard let dir = try? AppPaths.stickersDirectory() else { return nil }
        let url = dir.appendingPathComponent(entry.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 64, height: 64)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
            )

            Text(entry.displayName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
