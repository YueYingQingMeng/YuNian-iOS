import Compression
import Foundation

/// 最小 ZIP 读取器 —— 只做「按名字取一个条目」。
///
/// # 为什么自己写
///
/// `.polarisarchive` 是标准 ZIP，而本工程是**零第三方依赖**的
/// （PNG 的 zlib 包装也是手写的，见 `CharacterCardPNGExporter`）。
/// 为读一个备份包引入一个 ZIP 库不划算，而这个读取器只需要覆盖
/// 备份工具真实会产出的子集：
///
/// - 压缩方式：`0`（stored）+ `8`（deflate）
/// - 不支持：ZIP64、加密、分卷
///
/// 遇到不支持的情况**必须报错**，不能返回截断的数据 ——
/// 半个 SQLite 文件比没有文件更糟（会以"损坏"的形式暴露在别的层）。
///
/// # 为什么用内存映射
///
/// 备份包可能上百 MB。`Data(contentsOf:options: .mappedIfSafe)` 不读进内存，
/// 而下面所有解析都只在映射上做偏移访问。
enum AruArchive {

    enum Failure: Error, CustomStringConvertible, Equatable {
        case notZip
        case entryNotFound(String)
        case unsupportedCompression(method: UInt16, entry: String)
        case zip64Unsupported(String)
        case corrupt(String)

        var description: String {
            switch self {
            case .notZip:
                return "这不是一个 ZIP 文件（找不到 End of Central Directory 记录）"
            case let .entryNotFound(name):
                return "备份包里没有 `\(name)`"
            case let .unsupportedCompression(method, entry):
                return "`\(entry)` 用了不支持的压缩方式 \(method)（只支持 stored 与 deflate）"
            case let .zip64Unsupported(entry):
                return "`\(entry)` 用了 ZIP64 扩展，暂不支持"
            case let .corrupt(reason):
                return "备份包结构损坏：\(reason)"
            }
        }
    }

    /// 一个条目的元信息（只暴露调用方真正需要的）。
    struct Entry: Equatable {
        var name: String
        var uncompressedSize: Int

        /// 是不是中央目录里的目录条目（名字以 `/` 结尾）。
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    // ZIP 结构常量
    private enum Signature {
        static let endOfCentralDirectory: UInt32 = 0x0605_4B50
        static let centralDirectory: UInt32 = 0x0201_4B50
        static let localHeader: UInt32 = 0x0403_4B50
    }

    private static let endOfCentralDirectorySize = 22
    private static let centralDirectoryHeaderSize = 46
    private static let localHeaderSize = 30

    // MARK: - 公开接口

    /// 列出包内全部条目。
    static func entries(at url: URL) throws -> [Entry] {
        try entries(in: mappedData(at: url))
    }

    /// 取出一个条目的原始字节（已解压）。
    static func extract(_ name: String, from url: URL) throws -> Data {
        try extract(name, from: mappedData(at: url))
    }

    /// 包内是否包含某条目（不抛错的便利判断）。
    static func contains(_ name: String, at url: URL) -> Bool {
        (try? entries(at: url))?.contains { $0.name == name } ?? false
    }

    /// 列出包内全部条目（内存版 —— 已经持有 `Data` 时用，省一次映射）。
    static func entries(in data: Data) throws -> [Entry] {
        try centralDirectory(in: data).map {
            Entry(name: $0.name, uncompressedSize: $0.uncompressedSize)
        }
    }

    /// 取出一个条目的原始字节（内存版）。
    static func extract(_ name: String, from data: Data) throws -> Data {
        let records = try centralDirectory(in: data)
        guard let record = records.first(where: { $0.name == name }) else {
            throw Failure.entryNotFound(name)
        }
        return try extract(record, from: data)
    }

    // MARK: - 中央目录

    private struct Record {
        var name: String
        var compressionMethod: UInt16
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
        var usesDataDescriptor: Bool
    }

    private static func mappedData(at url: URL) throws -> Data {
        // `.mappedIfSafe`：大文件不占常驻内存。小文件行为等价于普通读。
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw Failure.corrupt("读不到文件（\(error.localizedDescription)）")
        }
    }

    private static func centralDirectory(in data: Data) throws -> [Record] {
        let eocd = try findEndOfCentralDirectory(in: data)

        func u16(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }

        let entryCount = Int(u16(eocd + 10))
        let directoryOffset = Int(u32(eocd + 16))

        // 0xFFFF / 0xFFFFFFFF 是 ZIP64 的哨兵值
        guard entryCount != 0xFFFF, directoryOffset != 0xFFFF_FFFF else {
            throw Failure.zip64Unsupported("中央目录")
        }
        guard directoryOffset >= 0, directoryOffset < data.count else {
            throw Failure.corrupt("中央目录偏移越界（\(directoryOffset)）")
        }

        var records: [Record] = []
        records.reserveCapacity(entryCount)
        var cursor = directoryOffset

        for _ in 0..<entryCount {
            guard cursor + centralDirectoryHeaderSize <= data.count else {
                throw Failure.corrupt("中央目录被截断")
            }
            guard u32(cursor) == Signature.centralDirectory else {
                throw Failure.corrupt("中央目录签名不匹配（偏移 \(cursor)）")
            }

            let flags = u16(cursor + 8)
            let method = u16(cursor + 10)
            let compressedSize = Int(u32(cursor + 20))
            let uncompressedSize = Int(u32(cursor + 24))
            let nameLength = Int(u16(cursor + 28))
            let extraLength = Int(u16(cursor + 30))
            let commentLength = Int(u16(cursor + 32))
            let localOffset = Int(u32(cursor + 42))

            guard cursor + centralDirectoryHeaderSize + nameLength <= data.count else {
                throw Failure.corrupt("条目标名被截断")
            }
            let nameStart = cursor + centralDirectoryHeaderSize
            guard let name = String(data: data[nameStart..<(nameStart + nameLength)],
                                    encoding: .utf8) else {
                throw Failure.corrupt("条目名不是 UTF-8")
            }

            records.append(Record(
                name: name,
                compressionMethod: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localOffset,
                // 标志位 3：大小写在数据描述符里，本地头里是 0 —— 必须用中央目录的值
                usesDataDescriptor: (flags & 0x08) != 0
            ))

            cursor = nameStart + nameLength + extraLength + commentLength
        }

        return records
    }

    /// 从尾部往前找 EOCD 签名。注释最长 65535 字节，所以最多回退这么远。
    private static func findEndOfCentralDirectory(in data: Data) throws -> Int {
        guard data.count >= endOfCentralDirectorySize else { throw Failure.notZip }

        let maxCommentLength = 0xFFFF
        let lowest = max(0, data.count - endOfCentralDirectorySize - maxCommentLength)
        var cursor = data.count - endOfCentralDirectorySize

        while cursor >= lowest {
            let signature = UInt32(data[cursor])
                | (UInt32(data[cursor + 1]) << 8)
                | (UInt32(data[cursor + 2]) << 16)
                | (UInt32(data[cursor + 3]) << 24)
            if signature == Signature.endOfCentralDirectory {
                return cursor
            }
            cursor -= 1
        }
        throw Failure.notZip
    }

    // MARK: - 解压

    private static func extract(_ record: Record, from data: Data) throws -> Data {
        guard record.localHeaderOffset >= 0,
              record.localHeaderOffset + localHeaderSize <= data.count else {
            throw Failure.corrupt("`\(record.name)` 的本地头偏移越界")
        }

        func u16(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }

        guard u32(record.localHeaderOffset) == Signature.localHeader else {
            throw Failure.corrupt("`\(record.name)` 的本地头签名不匹配")
        }

        let nameLength = Int(u16(record.localHeaderOffset + 26))
        let extraLength = Int(u16(record.localHeaderOffset + 28))
        let payloadStart = record.localHeaderOffset + localHeaderSize + nameLength + extraLength

        // 用中央目录的大小（本地头在 data descriptor 模式下是 0）
        let payloadEnd = payloadStart + record.compressedSize
        guard payloadStart >= 0, payloadEnd <= data.count else {
            throw Failure.corrupt("`\(record.name)` 的数据被截断")
        }
        let payload = data.subdata(in: payloadStart..<payloadEnd)

        switch record.compressionMethod {
        case 0:
            return payload
        case 8:
            return try inflate(payload, expectedSize: record.uncompressedSize, name: record.name)
        default:
            throw Failure.unsupportedCompression(method: record.compressionMethod, entry: record.name)
        }
    }

    /// 裸 DEFLATE 解压。
    ///
    /// ⚠️ `COMPRESSION_ZLIB` 在 Apple 的实现里是**裸 DEFLATE**（无 zlib 头尾），
    /// 正好就是 ZIP method 8 的格式。用标准 zlib 去解会报 `incorrect header check`。
    private static func inflate(_ payload: Data, expectedSize: Int, name: String) throws -> Data {
        guard expectedSize > 0 else { return Data() }

        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress else {
                return 0
            }
            return payload.withUnsafeBytes { source -> Int in
                guard let sourceBase = source.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    destinationBase, expectedSize,
                    sourceBase, payload.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }

        guard written == expectedSize else {
            throw Failure.corrupt("`\(name)` 解压后 \(written) 字节，与声明的 \(expectedSize) 不符")
        }
        return output
    }
}
