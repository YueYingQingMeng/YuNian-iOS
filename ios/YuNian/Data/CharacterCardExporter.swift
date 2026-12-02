import Foundation
import os
import UIKit

/// 角色卡导出（Tavern V2 JSON）——与 `CharacterCardImporter` 对称。
///
/// ## 为什么是对称的一半
/// 上一轮把"导入角色卡"接通了（引擎早就能解析 PNG/JSON，两端都没有入口）。
/// 只进不出等于把用户的东西锁在 App 里：换设备、分享给朋友、丢进别人的
/// SillyTavern，都需要**导出**。这也是"数据是你的"那条原则在角色层面的落点。
///
/// ## ⚠️ 导出的三处**已知损失**（界面必须如实说明，不能装作无损）
/// 1. **开场白为空**：`companions` 表没有这一列（两端都没有），
///    所以导入时就没存下来 → 导出只能是空串。
/// 2. **只带一本世界书**：角色可能有多本专属书；卡片格式的 `character_book`
///    只有一个位置，所以只嵌入**第一本启用的专属书**（并回报本数）。
/// 3. **只出 JSON，不出 PNG**：Tavern 社区多用 PNG 内嵌 `tEXt/chara`，
///    但要生成**合法 PNG** 得自己做 CRC32 + IDAT + zlib 包装
///    （`Compression` 只给 raw deflate，不是 zlib 流）。
///    在没把握产出"别人一定能导入"的文件之前，宁可只给 JSON，
///    也不放一个点了生成坏文件的按钮。
///
/// ## 为什么 JSON 仍然够用
/// V2 JSON 是角色卡的标准形态之一（SillyTavern 直接吃 `.json`），
/// 而且**能被我们自己的导入器原样吃回来** —— 往返测试就是按这个写的。
struct CharacterCardExporter {

    private static let log = Logger(subsystem: "com.yunian.ai", category: "card.export")

    struct ExportResult: Equatable {
        var json: String
        /// 建议文件名（已去掉路径分隔符等非法字符）。
        var fileName: String
        /// 嵌入的世界书名（nil = 没有专属世界书）。
        var embeddedBookName: String?
        var embeddedEntryCount: Int
        /// 这个角色一共有几本专属世界书（> 1 时界面要提示只带了第一本）。
        var ownedBookCount: Int
    }

    /// 从角色（+ 它自己的世界书）生成 V2 卡片 JSON。
    static func export(companion: CompanionRepository.Companion,
                       database: YuNianDatabase?) -> ExportResult {
        var ownedBooks: [WorldbookRepository.Book] = []
        if let database {
            ownedBooks = WorldbookRepository(database: database)
                .list()
                .filter { $0.companionId == companion.id && $0.enabled }
        }
        // 只取第一本（按列表顺序 = enabled 优先、updatedAt 倒序）
        let embedded = ownedBooks.first

        var data: [String: Any] = [
            "name": companion.name,
            // ST 的 description ← 我们的「背景」（导入时是反向映射，这里原路返回）
            "description": companion.backstory ?? "",
            "personality": companion.personality,
            "scenario": "",
            // ⚠️ 开场白不在库里：导出只能是空串（界面要说明）
            "first_mes": "",
            "mes_example": "",
            "system_prompt": companion.systemPrompt ?? "",
        ]
        if let speaking = companion.speakingStyle, !speaking.isEmpty {
            // ST 没有"说话风格"这个字段 → 附在 description 末尾，别丢
            let base = (data["description"] as? String) ?? ""
            data["description"] = base.isEmpty ? "说话风格：\(speaking)"
                                               : base + "\n\n说话风格：\(speaking)"
        }
        if let embedded,
           let bookJSON = worldbookObject(from: embedded.json) {
            data["character_book"] = bookJSON
        }

        let root: [String: Any] = [
            "spec": "chara_card_v2",
            "spec_version": "2.0",
            "data": data,
        ]
        let json = (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

        return ExportResult(
            json: json,
            fileName: sanitizedFileName(companion.name),
            embeddedBookName: embedded?.name,
            embeddedEntryCount: embedded?.entryCount ?? 0,
            ownedBookCount: ownedBooks.count
        )
    }

    /// 世界书那列的原文 → 对象（卡片里 `character_book` 要放对象，不是字符串）。
    ///
    /// ⚠️ `entries` **必须是容器**（对象或数组），只判"这个键在不在"是不够的：
    /// `{"entries":"x"}` 这种形状塞进卡片会让对方的导入器整张卡解析失败，
    /// 而我们的引擎解码器也只认 map / array 两种（`decodeEntries`）。
    /// （这条是 CI 用一条 `XCTAssertNil` 教我的 —— 我第一版只判了存在性。）
    static func worldbookObject(from raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["entries"],
              entries is [String: Any] || entries is [[String: Any]]
        else { return nil }
        return object
    }

    // MARK: - PNG 导出（Tavern 事实标准：tEXt/chara = base64(JSON)）

    /// PNG 导出的结果。JSON 文本仍在（界面「复制 JSON」不受影响）。
    struct PNGExportResult {
        var data: Data
        var fileName: String
        var embeddedBookName: String?
        var embeddedEntryCount: Int
        var ownedBookCount: Int
    }

    /// 导出 PNG 角色卡。
    ///
    /// ## 格式（SillyTavern / Character Card V2 的事实标准）
    /// - 标准 PNG（IHDR + IDAT + IEND），8bit RGB、无隔行；
    /// - `tEXt` chunk：keyword = `chara`，`\0` 分隔，值为 **base64(UTF-8 JSON)**。
    ///   这是社区读取卡片的地方 —— 图片本身只是壳。
    ///
    /// ## 为什么要自己拼 PNG
    /// `Compression` 框架的 `.zlib` 实际产出的是**裸 DEFLATE**（无 zlib 头、无 Adler-32），
    /// 直接塞进 IDAT 不是合法 zlib 流，解码器会拒绝。这里补上 `0x78 0x9C` 头与
    /// Adler-32 校验和，得到 RFC 1950 流。
    static func exportPNG(companion: CompanionRepository.Companion,
                          database: YuNianDatabase?) -> PNGExportResult? {
        let result = export(companion: companion, database: database)
        guard let png = makePNG(json: result.json, title: companion.name) else {
            log.error("PNG 生成失败：\(companion.name, privacy: .public)")
            return nil
        }
        return PNGExportResult(
            data: png,
            fileName: result.fileName + ".png",
            embeddedBookName: result.embeddedBookName,
            embeddedEntryCount: result.embeddedEntryCount,
            ownedBookCount: result.ownedBookCount
        )
    }

    /// 拼一张完整 PNG。
    static func makePNG(json: String, title: String) -> Data? {
        guard let image = renderCardImage(title: title) else {
            log.error("PNG 失败：renderCardImage 返回 nil")
            return nil
        }
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) // ‰PNG\r\n\x1a\n

        var ihdr = Data()
        ihdr.append(be32(UInt32(image.width)))
        ihdr.append(be32(UInt32(image.height)))
        // bit depth 8 / color type 2 (RGB) / compression 0 / filter 0 / interlace 0
        ihdr.append(contentsOf: [8, 2, 0, 0, 0])
        png.append(chunk("IHDR", ihdr))

        // tEXt: keyword "chara" + NUL + base64(JSON)（Latin-1，base64 全是 ASCII）
        var text = Data("chara".utf8)
        text.append(0)
        text.append(Data(Data(json.utf8).base64EncodedString().utf8))
        png.append(chunk("tEXt", text))

        png.append(chunk("IDAT", zlibCompress(scanlines(image.rgb,
                                                       width: image.width,
                                                       height: image.height))))
        png.append(chunk("IEND", Data()))
        return png
    }

    private struct RenderedImage {
        var width: Int
        var height: Int
        /// RGB888，逐行紧密排列（不含 PNG 的 filter 字节）。
        var rgb: Data
    }

    /// 画卡片图：深色渐变 + 名字。图片只是壳，不承载信息 ——
    /// 因此不迷信视觉，够用即可。
    private static func renderCardImage(title: String) -> RenderedImage? {
        let size = CGSize(width: 512, height: 768)
        // ⚠️ 必须钉死 scale = 1：默认格式按屏幕缩放（3x 机器上会生成
        // 1536×2304 的图，体积翻 9 倍，且与卡片尺寸预期不符）。
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(red: 0.14, green: 0.11, blue: 0.21, alpha: 1).cgColor,
                UIColor(red: 0.07, green: 0.06, blue: 0.11, alpha: 1).cgColor,
            ]
            if let gradient = CGGradient(colorsSpace: space,
                                         colors: colors as CFArray,
                                         locations: [0, 1]) {
                cg.drawLinearGradient(gradient,
                                      start: .zero,
                                      end: CGPoint(x: 0, y: size.height),
                                      options: [])
            }
            // 柔和光斑（固定位置，不随机 —— 导出应当可复现）
            cg.setFillColor(UIColor(red: 0.60, green: 0.45, blue: 0.95, alpha: 0.22).cgColor)
            cg.fillEllipse(in: CGRect(x: 316, y: 96, width: 300, height: 300))

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 52, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            let captionAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .medium),
                .foregroundColor: UIColor(white: 1, alpha: 0.55),
                .paragraphStyle: paragraph,
            ]
            let displayName = title.isEmpty ? "角色卡" : title
            (displayName as NSString).draw(
                in: CGRect(x: 32, y: 520, width: size.width - 64, height: 72),
                withAttributes: nameAttrs
            )
            ("予念 · 角色卡" as NSString).draw(
                in: CGRect(x: 32, y: 596, width: size.width - 64, height: 32),
                withAttributes: captionAttrs
            )
        }
        guard let cgImage = image.cgImage else {
            log.error("PNG 失败：UIImage.cgImage 为 nil（size=\(image.size.width, privacy: .public)x\(image.size.height, privacy: .public)）")
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height
        // ⚠️ 不要在 iOS 上直接建 24bpp（`CGImageAlphaInfo.none` + RGB）
        // 的 CGContext —— 实测返回 nil。先用 RGBA（premultipliedLast，永远支持）
        // 画一遍，再把每像素第 4 个字节丢掉，得到 PNG 需要的 RGB888。
        var rgba = Data(count: width * height * 4)
        let ok: Bool = rgba.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(data: base,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else {
            log.error("PNG 失败：CGContext(RGBA) 创建或绘制失败")
            return nil
        }
        var rgb = Data(capacity: width * height * 3)
        rgba.withUnsafeBytes { ptr in
            let src = ptr.bindMemory(to: UInt8.self)
            for i in 0..<(width * height) {
                let base = i * 4
                rgb.append(src[base])
                rgb.append(src[base + 1])
                rgb.append(src[base + 2])
            }
        }
        return RenderedImage(width: width, height: height, rgb: rgb)
    }

    /// RGB → PNG 扫描线：每行前置一个 filter 字节（0 = None）。
    static func scanlines(_ rgb: Data, width: Int, height: Int) -> Data {
        let stride = width * 3
        var out = Data(capacity: (stride + 1) * height)
        for y in 0..<height {
            out.append(0)
            out.append(rgb[(y * stride)..<((y + 1) * stride)])
        }
        return out
    }

    /// RFC 1950 zlib 流 = 头(0x78 0x9C) + 裸 DEFLATE + Adler-32(大端)。
    ///
    /// ⚠️ `(NSData).compressed(using: .zlib)` 实测输出的是**裸 DEFLATE**
    /// （没有 0x78 头、没有校验和）——名字有误导性。必须自己补齐，
    /// 否则 IDAT 不是合法 zlib 流，PNG 解码器会拒绝整张图。
    static func zlibCompress(_ data: Data) -> Data {
        let deflated = (try? (data as NSData).compressed(using: .zlib) as Data) ?? Data()
        var out = Data([0x78, 0x9C])
        out.append(deflated)
        out.append(be32(adler32(data)))
        return out
    }

    /// CRC-32（PNG 用，多项式 0xEDB88320）。
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    /// Adler-32（zlib 流尾校验）。
    static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }

    /// PNG chunk：长度(4, 大端) + 类型(4) + 数据 + CRC(4, 类型+数据)。
    static func chunk(_ type: String, _ payload: Data) -> Data {
        let typeData = Data(type.utf8)
        var out = be32(UInt32(payload.count))
        out.append(typeData)
        out.append(payload)
        var crcInput = typeData
        crcInput.append(payload)
        out.append(be32(crc32(crcInput)))
        return out
    }

    static func be32(_ value: UInt32) -> Data {
        Data([
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ])
    }

    /// 文件名清洗：去掉路径分隔符与各平台的非法字符，并兜底成可读名。
    static func sanitizedFileName(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = name.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = cleaned.count > 40 ? String(cleaned.prefix(40)) : cleaned
        return capped.isEmpty ? "character-card" : capped
    }
}
