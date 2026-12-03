import SwiftUI

/// 设计实验室 —— 按《予念 · 视觉风格 Prompt》v1 实现。
///
/// 一句话定位：**暖光里，被记住的安心**
/// 北极星：用户第一眼应感觉"像在和一个人待在一起"。
///
/// ## 与上一版的区别
/// 上一版是冷调深灰（照 Aru）。这一版按定稿改为**暖炭褐**：
/// 深色是"夜里的陪伴"，浅色是"白天的陪伴"，各自独立设计，不是反色。
@main
struct YuNianDesignLabApp: App {
    init() {
        LabAppearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            LabRootView()
        }
    }
}

/// 系统控件的全局外观。
///
/// ## 为什么必须用 UIKit appearance proxy
/// `.searchable` 生成的搜索框、`TabView` 的底栏，都是 UIKit 控件包装的。
/// SwiftUI 修饰符改不动它们的**内部背景色**（试过 `.tint` / `toolbarBackground`，
/// 搜索框在浅色下仍是系统灰）。只能在 App 启动时用 appearance 改一次。
///
/// ⚠️ 这里必须同时处理浅色与深色，否则切换外观后颜色不会跟着变。
enum LabAppearance {
    static func apply() {
        // 搜索框：跟随画布底色，不用系统灰
        let searchLight = LabTheme.lightElevated
        let searchDark = LabTheme.darkSurface

        UISearchBar.appearance().backgroundImage = UIImage()
        UISearchBar.appearance().barTintColor = .clear

        UITextField.appearance(whenContainedInInstancesOf: [UISearchBar.self])
            .backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(searchDark)
                    : UIColor(searchLight)
            }
        UITextField.appearance(whenContainedInInstancesOf: [UISearchBar.self])
            .layer.cornerRadius = 10

        // 标签栏：跟随画布
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithTransparentBackground()
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }
}

// MARK: - 时段

/// 时段色温：只改底色，幅度极小。
/// 按设备本地时间判断，**不暗示角色"醒着/睡着"**（真诚）。
enum LabPeriod: String, CaseIterable {
    case day      // 5–17
    case evening  // 17–22
    case night    // 22–5

    static func current(_ date: Date = Date()) -> LabPeriod {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<17:  return .day
        case 17..<22: return .evening
        default:      return .night
        }
    }
}

// MARK: - 主题

enum LabTheme {

    // MARK: 深色（夜里的陪伴）

    static func darkBG(_ period: LabPeriod) -> Color {
        switch period {
        case .day:     return Color(hex: 0x161310)
        case .evening: return Color(hex: 0x18140F)
        case .night:   return Color(hex: 0x120F0C)
        }
    }
    static let darkSurface = Color(hex: 0x221D18)
    static let darkElevated = Color(hex: 0x2B251F)
    static let darkTextPrimary = Color(hex: 0xF2EAE0)
    static let darkTextSecondary = Color(hex: 0xB8AC9E)
    static let darkTextTertiary = Color(hex: 0x968B7E)
    static let darkAccent = Color(hex: 0xE3A46D)
    static let darkUserBubble = Color(hex: 0x6B4F36)
    static let darkUserBubbleText = Color(hex: 0xF6EDE3)
    static let darkHairline = Color.white.opacity(0.10)
    static let darkBubbleStroke = Color(red: 1, green: 0.941, blue: 0.863).opacity(0.08)
    static let darkDanger = Color(hex: 0xE08A7A)

    // MARK: 浅色（白天的陪伴）

    static func lightBG(_ period: LabPeriod) -> Color {
        switch period {
        case .day:     return Color(hex: 0xF7F1E8)
        case .evening: return Color(hex: 0xF4EBDD)
        case .night:   return Color(hex: 0xEFE5D7)
        }
    }
    static let lightSurface = Color(hex: 0xEFE6DA)
    static let lightElevated = Color(hex: 0xFFFBF5)
    static let lightTextPrimary = Color(hex: 0x2A2118)
    static let lightTextSecondary = Color(hex: 0x4E4338)
    static let lightTextTertiary = Color(hex: 0x6F6355)
    static let lightAccent = Color(hex: 0x8F5A2E)
    static let lightUserBubble = Color(hex: 0x9E6636)
    static let lightUserBubbleText = Color.white
    static let lightHairline = Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.12)
    static let lightBubbleStroke = Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.08)
    static let lightDanger = Color(hex: 0xA84A3A)

    // MARK: 角色色推导
    //
    // 每个角色只定义一个色相 h，其余由规则推导。
    // 禁用色相 255°–315°（紫区），饱和度上限 52% / 66%。

    enum CharacterHue: Double, CaseIterable {
        case terracotta = 28
        case coral      = 10
        case celadon    = 175
        case seaSalt    = 205
        case roseGray   = 345
        case moss       = 140

        static func forName(_ name: String) -> CharacterHue {
            let all = CharacterHue.allCases
            let hash = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
            return all[abs(hash) % all.count]
        }
    }

    static func darkAccent(hue: Double) -> Color {
        Color(hue: hue / 360, saturation: 0.52, brightness: 0.89)
    }
    static func darkUserBubble(hue: Double) -> Color {
        Color(hue: hue / 360, saturation: 0.50, brightness: 0.42)
    }
    static func lightAccent(hue: Double) -> Color {
        Color(hue: hue / 360, saturation: 0.62, brightness: 0.56)
    }
    static func lightUserBubble(hue: Double) -> Color {
        Color(hue: hue / 360, saturation: 0.66, brightness: 0.62)
    }

    // MARK: 间距与圆角（Prompt 原文数值）

    static let pageMargin: CGFloat = 20
    static let bubbleMargin: CGFloat = 16
    static let bubbleRadius: CGFloat = 20
    static let bubbleTailRadius: CGFloat = 6
    static let groupRadius: CGFloat = 16
    static let composerRadius: CGFloat = 20
    static let bubblePaddingH: CGFloat = 14
    static let bubblePaddingV: CGFloat = 10
    static let sameSenderGap: CGFloat = 3
    static let newSenderGap: CGFloat = 12
    static let dividerGap: CGFloat = 24
    static let sectionGap: CGFloat = 28
}

// MARK: - 环境：时段

private struct LabPeriodKey: EnvironmentKey {
    static let defaultValue: LabPeriod = .current()
}

extension EnvironmentValues {
    var labPeriod: LabPeriod {
        get { self[LabPeriodKey.self] }
        set { self[LabPeriodKey.self] = newValue }
    }
}

// MARK: - Color(hex:)

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - 可复用组件

struct LabBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.labPeriod) private var period

    var body: some View {
        (scheme == .dark ? LabTheme.darkBG(period) : LabTheme.lightBG(period))
            .ignoresSafeArea()
    }
}

/// 头像：圆形 + 1pt 强调色描边环（40% 透明度），**不加模糊光晕**。
struct LabAvatar: View {
    let name: String
    var size: CGFloat = 48

    @Environment(\.colorScheme) private var scheme

    private var hue: Double {
        LabTheme.CharacterHue.forName(name).rawValue
    }
    private var accent: Color {
        scheme == .dark ? LabTheme.darkAccent(hue: hue)
                        : LabTheme.lightAccent(hue: hue)
    }

    var body: some View {
        ZStack {
            Circle().fill(accent.opacity(0.22))
            Text(String(name.prefix(1)))
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(accent)
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(accent.opacity(0.4), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

// MARK: - 数据

struct LabMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isFromUser: Bool
    let timestamp: Date
    var memoryHint: String? = nil
    var reasoningSeconds: Int? = nil
}

struct LabConversation: Identifiable {
    let id = UUID()
    let name: String
    let preview: String
    let timestamp: Date
    var unread: Bool = false
    var messages: [LabMessage] = []
}

@MainActor
final class LabStore: ObservableObject {
    @Published var conversations: [LabConversation] = [
        LabConversation(
            name: "小鱼",
            preview: "辛苦啦。要不要跟我说说今天发生了什么？",
            timestamp: Date().addingTimeInterval(-3600),
            unread: true,
            messages: [
                LabMessage(text: "你好呀，我是小鱼。今天过得怎么样？",
                           isFromUser: false,
                           timestamp: Date().addingTimeInterval(-7200)),
                LabMessage(text: "刚下班，有点累",
                           isFromUser: true,
                           timestamp: Date().addingTimeInterval(-5400)),
                LabMessage(text: "辛苦啦。要不要跟我说说今天发生了什么？我听着呢。",
                           isFromUser: false,
                           timestamp: Date().addingTimeInterval(-5000),
                           memoryHint: "记得 · 你说过最近项目很多",
                           reasoningSeconds: 2),
            ]
        ),
        LabConversation(
            name: "林晚",
            preview: "早点休息，明天见 🌙",
            timestamp: Date().addingTimeInterval(-86400),
            messages: [
                LabMessage(text: "今天先聊到这儿吧",
                           isFromUser: true,
                           timestamp: Date().addingTimeInterval(-90000)),
                LabMessage(text: "早点休息，明天见 🌙",
                           isFromUser: false,
                           timestamp: Date().addingTimeInterval(-86400)),
            ]
        ),
        LabConversation(
            name: "阿澈",
            preview: "还没有聊天记录",
            timestamp: Date().addingTimeInterval(-172800),
            messages: []
        ),
    ]
}

// MARK: - 根视图

struct LabRootView: View {
    @StateObject private var store = LabStore()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @State private var period: LabPeriod = .current()

    @State private var autoPath: [UUID] = {
        let env = ProcessInfo.processInfo.environment["YN_LAB_SCREEN"]
        let convs = LabStore().conversations
        if env == "chat", let first = convs.first { return [first.id] }
        if env == "empty", let third = convs.last { return [third.id] }
        return []
    }()

    @State private var initialTab: Int = {
        switch ProcessInfo.processInfo.environment["YN_LAB_SCREEN"] {
        case "me": return 2
        case "contacts": return 1
        default: return 0
        }
    }()

    private var accentColor: Color {
        scheme == .dark ? LabTheme.darkAccent : LabTheme.lightAccent
    }

    var body: some View {
        ZStack {
            LabBackground()

            TabView(selection: $initialTab) {
                NavigationStack(path: $autoPath) {
                    LabConversationListView(store: store)
                        .navigationDestination(for: UUID.self) { id in
                            if let conv = store.conversations.first(where: { $0.id == id }) {
                                LabChatView(conversation: conv)
                            }
                        }
                }
                .tabItem { Label("消息", systemImage: "bubble.left") }
                .tag(0)

                LabContactsView()
                    .tabItem { Label("通讯录", systemImage: "person.2") }
                    .tag(1)

                LabMeView()
                    .tabItem { Label("我", systemImage: "person.crop.circle") }
                    .tag(2)
            }
            .tint(accentColor)
            // Tab 栏背景跟随画布（系统默认在浅色下是白，与米色底割裂）
            .toolbarBackground(
                scheme == .dark ? LabTheme.darkBG(period) : LabTheme.lightBG(period),
                for: .tabBar
            )
            .toolbarBackground(.visible, for: .tabBar)
        }
        .environment(\.labPeriod, period)
        // 时段色温：仅在回到前台或切换页面时过渡，用户阅读时绝不变色。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                withAnimation(.easeInOut(duration: 0.6)) { period = .current() }
            }
        }
        .onChange(of: initialTab) { _, _ in
            withAnimation(.easeInOut(duration: 0.6)) { period = .current() }
        }
    }
}
