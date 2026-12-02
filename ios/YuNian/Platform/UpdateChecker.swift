import Foundation
import os

/// 检查更新 —— 查 GitHub Release（BACKLOG B14）。
///
/// ## 为什么是 GitHub Release 而不是 App Store
/// 这个 App 目前**没有上架**（免费签名、自签分发）。App Store 的
/// `SKStoreReviewController` / `itms-apps://` 那套在这里没有意义 ——
/// 用户拿不到更新。唯一真实的更新源是 GitHub Release。
///
/// ## 为什么不引入第三方库
/// 只做两件事：GET 一个 JSON、比较版本号。为此加一个依赖不值得，
/// 而且这个仓库的既有约定是「能用系统 API 就不引库」。
///
/// ## 为什么不自动检查
/// - 用户没要求就不该发网络请求（隐私与流量）
/// - iOS 没有后台常驻，只能「打开 App 时查」，语义上更像"手动检查"
/// 所以入口放在「我 → 关于 → 检查更新」，由用户主动触发。
enum UpdateChecker {

    private static let log = Logger(subsystem: "com.yunian.ai", category: "update")

    /// 仓库坐标 —— 与 `README` 里的发布地址一致。
    static let repository = "YueYingQingMeng/YuNian-iOS"

    /// 检查结果。
    enum Result: Equatable {
        /// 有新版本。
        case updateAvailable(current: String, latest: String, url: URL)
        /// 已是最新。
        case upToDate(current: String)
        /// 失败（网络 / 解析 / 仓库不可达）。`message` 给用户看。
        case failed(String)
    }

    /// GitHub Release 的最小字段子集。
    ///
    /// ⚠️ 只解 `tag_name` 与 `html_url`：其余字段（body / assets / draft…）
    /// 我们不用，解多了只会在 GitHub 改格式时先崩。
    private struct Release: Decodable {
        let tagName: String
        let htmlUrl: String
        let prerelease: Bool

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
            case prerelease
        }
    }

    /// 当前 App 版本（`CFBundleShortVersionString`）。
    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// 查最新 Release。
    ///
    /// - Note: 用 `/releases` 而不是 `/releases/latest` —— 后者**不返回预发布版本**，
    ///   而这个项目的分发恰恰以 `v1.0.0-ios-beta.N` 这类预发布为主。
    ///   拉列表后自己挑第一个非 draft 的。
    static func check() async -> Result {
        let current = currentVersion
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases") else {
            return .failed("更新地址配置有误")
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub API 对无 User-Agent 的请求返回 403。
        request.setValue("YuNian-iOS/\(current)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let http = response as? HTTPURLResponse else {
                return .failed("服务器响应异常")
            }
            guard http.statusCode == 200 else {
                log.notice("检查更新失败：HTTP \(http.statusCode, privacy: .public)")
                return .failed("服务器返回 \(http.statusCode)")
            }

            let releases = try JSONDecoder().decode([Release].self, from: data)
            // 列表按发布时间倒序，取第一个非预发布；没有就退回第一个。
            guard let latest = releases.first(where: { !$0.prerelease }) ?? releases.first else {
                return .failed("还没有发布过版本")
            }

            let latestVersion = normalize(latest.tagName)
            guard let latestURL = URL(string: latest.htmlUrl) else {
                return .failed("发布页地址无效")
            }

            if compare(latestVersion, current) > 0 {
                return .updateAvailable(current: current, latest: latestVersion, url: latestURL)
            }
            return .upToDate(current: current)

        } catch let error as URLError where error.code == .notConnectedToInternet {
            return .failed("没有网络连接")
        } catch is DecodingError {
            log.notice("检查更新失败：JSON 解析异常")
            return .failed("更新信息格式有变化，请稍后再试")
        } catch {
            log.notice("检查更新失败：\(error.localizedDescription, privacy: .public)")
            return .failed("检查失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 版本号比较

    /// `v1.0.0-ios-beta.3` → `1.0.0`
    ///
    /// 这个仓库的 tag 带平台前缀与阶段后缀（见 `project.yml` 的
    /// `MARKETING_VERSION` 注释）。直接拿 tag 跟 `1.0.0` 比会永远不等。
    static func normalize(_ tag: String) -> String {
        var s = tag
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        // 截掉第一个非数字非点的部分（`-ios-beta.3` 之类）
        let digitsAndDots = s.prefix { $0.isNumber || $0 == "." }
        return String(digitsAndDots).trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// 语义化版本比较：`1.2.3` vs `1.10.0`。
    ///
    /// ⚠️ **不能按字符串比**：字符串比较下 `"1.10.0" < "1.9.0"`（逐字符 `'1'<'9'`），
    /// 于是用户装了 1.9.0 却永远提示"已是最新"。
    /// 必须逐段转成整数比较。
    ///
    /// - Returns: 正数表示 `a > b`，0 相等，负数 `a < b`。
    static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}
