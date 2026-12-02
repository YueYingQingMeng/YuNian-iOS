import XCTest
import UIKit
@testable import YuNian

/// 角色卡 PNG 导出（第 258 轮，BACKLOG B7）。
///
/// ## 守什么
/// 这一段是**纯算法**，错了不会报编译错，只会生成一张
/// "我们的导入器能读、别人的读不了"的文件 —— 那正是 BACKLOG 里
/// 「必须是真实可被其它实现读取的 PNG」这句话的意思。
/// 所以这里同时验：
/// 1. CRC32 / Adler-32 的标准金标向量；
/// 2. zlib 流能被 Foundation 解回原文；
/// 3. PNG 的 chunk 长度/CRC/IHDR 字段逐项正确；
/// 4. **往返**：生成 → `CharacterCardImporter.preview(bytes:)` 能读回人设。
final class CharacterCardPNGTests: XCTestCase {

    // MARK: - 校验和

    func testCRC32KnownVector() {
        // 标准测试向量：RFC 1952 / zlib 文档里的经典用例
        XCTAssertEqual(CharacterCardExporter.crc32(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testAdler32KnownVector() {
        // "Wikipedia" → 0x11E60398（zlib 文档示例）
        XCTAssertEqual(CharacterCardExporter.adler32(Data("Wikipedia".utf8)), 0x11E6_0398)
    }

    // MARK: - zlib 流

    func testZlibStreamHasHeaderAndTrailer() {
        let raw = Data(repeating: 0x41, count: 1024)
        let wrapped = CharacterCardExporter.zlibCompress(raw)
        XCTAssertEqual(wrapped.prefix(2), Data([0x78, 0x9C]), "zlib 头")
        // 尾 4 字节应等于 Adler-32（大端）
        let expected = CharacterCardExporter.be32(CharacterCardExporter.adler32(raw))
        XCTAssertEqual(wrapped.suffix(4), expected, "zlib 尾校验和")
    }

    func testZlibPayloadDecompressesBack() throws {
        let raw = Data("hello hello hello hello hello".utf8)
        let wrapped = CharacterCardExporter.zlibCompress(raw)
        // 去掉 2 字节 zlib 头与 4 字节 Adler 尾，剩下的就是裸 DEFLATE；
        // Foundation 的 decompressed(using: .zlib) 正好吃这个形态。
        let deflate = wrapped.dropFirst(2).dropLast(4)
        let restored = try (Data(deflate) as NSData).decompressed(using: .zlib) as Data
        XCTAssertEqual(restored, raw)
    }

    func testScanlinesPrefixedWithFilterByte() {
        let rgb = Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]) // 2x2 RGB
        let scan = CharacterCardExporter.scanlines(rgb, width: 2, height: 2)
        XCTAssertEqual(scan.count, (2 * 3 + 1) * 2)
        XCTAssertEqual(scan[0], 0)
        XCTAssertEqual(scan[7], 0)
        XCTAssertEqual(Array(scan[1..<7]), [1, 2, 3, 4, 5, 6])
    }

    // MARK: - PNG 结构

    /// 极简 PNG chunk 解析（测试专用，故意不复用被测代码里的 chunk 写入逻辑）。
    private struct ParsedChunk {
        var type: String
        var payload: Data
        var crcStored: UInt32
    }

    private func parsePNG(_ data: Data) throws -> [ParsedChunk] {
        let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertEqual(data.prefix(8), signature)

        var chunks: [ParsedChunk] = []
        var offset = 8
        while offset + 12 <= data.count {
            let length = Int(readBE32(data, offset))
            guard offset + 12 + length <= data.count else {
                XCTFail("chunk 长度越界")
                break
            }
            let typeData = data.subdata(in: (offset + 4)..<(offset + 8))
            let type = String(data: typeData, encoding: .ascii) ?? "????"
            let payload = data.subdata(in: (offset + 8)..<(offset + 8 + length))
            let storedCRC = readBE32(data, offset + 8 + length)
            var crcInput = typeData
            crcInput.append(payload)
            XCTAssertEqual(CharacterCardExporter.crc32(crcInput), storedCRC,
                           "chunk \(type) 的 CRC 不对")
            chunks.append(ParsedChunk(type: type, payload: payload, crcStored: storedCRC))
            offset += 12 + length
            if type == "IEND" { break }
        }
        return chunks
    }

    private func readBE32(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private func sampleJSON(name: String = "小鱼") -> String {
        """
        {"spec":"chara_card_v2","spec_version":"2.0","data":{"name":"\(name)",
         "description":"一个测试角色","personality":"温柔","scenario":"","first_mes":"",
         "mes_example":"","system_prompt":""}}
        """
    }

    func testMakePNGStructure() throws {
        let png = try XCTUnwrap(CharacterCardExporter.makePNG(json: sampleJSON(), title: "小鱼"))
        let chunks = try parsePNG(png)
        let types = chunks.map(\.type)
        XCTAssertEqual(types.first, "IHDR")
        XCTAssertEqual(types.last, "IEND")
        XCTAssertTrue(types.contains("tEXt"))
        XCTAssertTrue(types.contains("IDAT"))

        // IHDR：512x768 / 8bit / RGB
        let ihdr = try XCTUnwrap(chunks.first { $0.type == "IHDR" }?.payload)
        XCTAssertEqual(ihdr.count, 13)
        XCTAssertEqual(readBE32(ihdr, 0), 512)
        XCTAssertEqual(readBE32(ihdr, 4), 768)
        XCTAssertEqual(ihdr[8], 8)
        XCTAssertEqual(ihdr[9], 2)

        // tEXt: "chara\0<base64>"
        let text = try XCTUnwrap(chunks.first { $0.type == "tEXt" }?.payload)
        let separator = try XCTUnwrap(text.firstIndex(of: 0))
        XCTAssertEqual(String(data: text[text.startIndex..<separator], encoding: .utf8), "chara")
        let base64 = String(data: text[(separator + 1)...], encoding: .utf8) ?? ""
        let jsonData = try XCTUnwrap(Data(base64Encoded: base64))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(root["spec"] as? String, "chara_card_v2")
        XCTAssertEqual((root["data"] as? [String: Any])?["name"] as? String, "小鱼")

        // IDAT → 解压后长度 = 行数 × (宽×3 + 1)
        let idat = chunks.filter { $0.type == "IDAT" }.reduce(Data()) { $0 + $1.payload }
        XCTAssertEqual(idat.prefix(2), Data([0x78, 0x9C]))
        let raw = try (Data(idat.dropFirst(2).dropLast(4)) as NSData)
            .decompressed(using: .zlib) as Data
        XCTAssertEqual(raw.count, 768 * (512 * 3 + 1))
    }

    func testPNGIsDecodableBySystem() throws {
        let png = try XCTUnwrap(CharacterCardExporter.makePNG(json: sampleJSON(), title: "小鱼"))
        let image = try XCTUnwrap(UIImage(data: png), "系统解码器应能读出这张 PNG")
        XCTAssertEqual(Int(image.size.width), 512)
        XCTAssertEqual(Int(image.size.height), 768)
    }

    /// 往返：我们生成的 PNG 要能被**自己的导入器**读回来。
    /// 导入器走的是与 Rust 引擎同一套 PNG 解析（只认 tEXt/chara + base64 JSON）。
    func testRoundTripThroughImporter() throws {
        let png = try XCTUnwrap(CharacterCardExporter.makePNG(json: sampleJSON(), title: "小鱼"))
        let preview = try XCTUnwrap(CharacterCardImporter.preview(bytes: png),
                                    "生成的 PNG 应能被导入器解析")
        XCTAssertEqual(preview.resolvedName, "小鱼")
        XCTAssertEqual(preview.personality, "温柔")
    }

    func testFileNameGetsPNGSuffix() {
        // exportPNG 的文件名规则由 ExportResult.fileName + ".png" 决定；
        // 这里只锁"清洗后不会带路径分隔符"这一条。
        XCTAssertFalse(CharacterCardExporter.sanitizedFileName("a/b:c").contains("/"))
    }
}
