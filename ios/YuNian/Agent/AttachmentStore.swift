import Foundation
import os

/// 聊天附件落盘（图片 / 语音 / 视频）。
///
/// # 为什么单独抽出来（第 280 轮）
///
/// 落盘这件事原来只在 `ChatSession.saveAttachment` 里，是实例私有方法 ——
/// 群聊页要发图时没法用，只能另抄一份。抄一份的代价不是代码量，
/// 是**文件名规则分叉**：群聊按时间戳命名、单聊按 `img_<ms>_<uuid6>` 命名，
/// 历史装载时 `AppPaths.attachmentURL(forLink:)` 同时要认两种，
/// 出问题时「哪条消息的图丢了」只能靠人肉比对。
///
/// 所以规则只留这一份，单聊与群聊共用。
enum AttachmentStore {

    private static let log = Logger(subsystem: "com.yunian.ai", category: "AttachmentStore")

    /// 把附件写进 `attachments/`，返回文件名与最终位置。
    ///
    /// - `data` 有值 → 直接写字节（图片、语音）；
    /// - 只有 `url` → **拷文件**而不是读进内存（视频几十 MB，不该过一次 RAM）。
    ///
    /// 返回 `nil` 表示落盘失败。调用方按「消息仍可见、重启后少这一条」处理，
    /// 与既有取舍一致：不能因为存不下来就把消息挡在屏幕上。
    static func save(_ attachment: MessageAttachment) -> (fileName: String, url: URL)? {
        let ext = attachment.fileExtension
        let name = "img_\(Int(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(6)).\(ext)"
        guard let dir = try? AppPaths.attachmentsDirectory() else { return nil }
        let target = dir.appendingPathComponent(name)

        do {
            if let data = attachment.data {
                try data.write(to: target, options: .atomic)
            } else if let url = attachment.url {
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: url, to: target)
            } else {
                return nil
            }
            return (name, target)
        } catch {
            log.error("附件落盘失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
