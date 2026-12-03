import SwiftUI

/// 设计实验室 —— 参考 Aru 的视觉语言重做。
///
/// ## 从 Aru 学到的六件事
/// 1. **深色氛围底**：近黑背景 + 极淡渐变，内容浮在上面
/// 2. **大号轻字重标题**：30pt light，不是 34pt bold
/// 3. **细边框卡片**：白 7% 描边，不用投影（深色底上投影看不见只会脏）
/// 4. **大留白节奏**：区块间 28–32pt，卡片内 18–20pt
/// 5. **小号元信息**：11–12pt 三级灰，作为"呼吸"
/// 6. **聊天里 AI 是文字、用户是气泡**：不对称，才有对话感
@main
struct YuNianDesignLabApp: App {
    var body: some Scene {
        WindowGroup {
            LabRootView()
        }
    }
}

// MARK: - 主题

enum LabTheme {

    // MARK: 颜色

    /// 页面底：近黑，略带暖调（纯黑在 OLED 上像关机）。
    static let canvas = Color(red: 0.043, green: 0.043, blue: 0.051)
    /// 画布顶部微亮，形成"光从上面来"的体积感。
    static let canvasTop = Color(red: 0.078, green: 0.078, blue: 0.090)
    /// 卡片底。
    static let card = Color(red: 0.086, green: 0.086, blue: 0.098)
    /// 卡片描边（白 7%）。
    static let cardStroke = Color.white.opacity(0.07)
    /// 更亮一档的卡片（用于需要突出的块）。
    static let cardRaised = Color(red: 0.11, green: 0.11, blue: 0.125)

    static let textPrimary = Color(red: 0.949, green: 0.949, blue: 0.961)
    static let textSecondary = Color(red: 0.70, green: 0.70, blue: 0.73)
    static let textTertiary = Color(red: 0.46, green: 0.46, blue: 0.49)

    /// 品牌强调色（柔和紫罗兰，不刺眼）。
    static let accent = Color(red: 0.58, green: 0.52, blue: 0.90)

    /// 角色专属色：低饱和、深色底上不刺眼。
    static func characterColor(_ name: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.35, green: 0.68, blue: 0.60),  // 雾青
            Color(red: 0.78, green: 0.52, blue: 0.62),  // 藕粉
            Color(red: 0.55, green: 0.52, blue: 0.85),  // 雾紫
            Color(red: 0.80, green: 0.62, blue: 0.42),  // 蜜金
        ]
        let hash = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[abs(hash) % palette.count]
    }

    // MARK: 字号（Aru 的节奏：大标题轻、正文适中、元信息极小）

    /// 页面主标题：30pt light。轻字重在深色底上显贵。
    static func heroFont(_ size: CGFloat = 30) -> Font {
        .system(size: size, weight: .light)
    }
    /// 卡片标题：17pt medium。
    static let cardTitle = Font.system(size: 17, weight: .medium)
    /// 正文：16pt regular。
    static let body = Font.system(size: 16, weight: .regular)
    /// 副标题：14pt。
    static let subhead = Font.system(size: 14, weight: .regular)
    /// 元信息：12pt。
    static let meta = Font.system(size: 12, weight: .regular)
    /// 极小标签：11pt。
    static let micro = Font.system(size: 11, weight: .medium)

    // MARK: 间距

    static let pageMargin: CGFloat = 20
    static let cardRadius: CGFloat = 20
    static let cardPadding: CGFloat = 18
    static let sectionGap: CGFloat = 28

    // MARK: 时段

    static func timeGreeting(_ date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<11:  return "早安"
        case 11..<18: return "在的"
        case 18..<23: return "晚上好"
        default:      return "还没睡呀"
        }
    }
}

// MARK: - 可复用组件

/// 卡片：细边框 + 微光，不用投影（深色底上投影看不见，只会脏）。
struct LabCard<Content: View>: View {
    var padding: CGFloat = LabTheme.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: LabTheme.cardRadius, style: .continuous)
                    .fill(LabTheme.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: LabTheme.cardRadius, style: .continuous)
                            .strokeBorder(LabTheme.cardStroke, lineWidth: 1)
                    )
            )
    }
}

/// 画布：近黑底 + 顶部极淡的暖光。
struct LabCanvas: View {
    var body: some View {
        ZStack {
            LabTheme.canvas
            LinearGradient(
                colors: [LabTheme.canvasTop, LabTheme.canvas],
                startPoint: .top,
                endPoint: .center
            )
            .opacity(0.9)
        }
        .ignoresSafeArea()
    }
}

/// 头像：圆形，角色色渐变底 + 首字。
struct LabAvatar: View {
    let name: String
    var size: CGFloat = 44
    var color: Color = LabTheme.accent

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.85), color.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(String(name.prefix(1)))
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - 数据

struct LabMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isFromUser: Bool
    let timestamp: Date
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
                           timestamp: Date().addingTimeInterval(-5000)),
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
    @State private var autoPath: [UUID] = {
        let env = ProcessInfo.processInfo.environment["YN_LAB_SCREEN"]
        let convs = LabStore().conversations
        if env == "chat", let first = convs.first { return [first.id] }
        if env == "empty", let third = convs.last { return [third.id] }
        return []
    }()

    /// 调试：`YN_LAB_SCREEN=me|contacts` 直接切到对应 tab。
    @State private var initialTab: Int = {
        switch ProcessInfo.processInfo.environment["YN_LAB_SCREEN"] {
        case "me": return 2
        case "contacts": return 1
        default: return 0
        }
    }()

    var body: some View {
        ZStack {
            LabCanvas()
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
            .tint(LabTheme.accent)
        }
    }
}

struct LabPlaceholderPage: View {
    let title: String
    let icon: String

    var body: some View {
        ZStack {
            LabCanvas()
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(LabTheme.textTertiary)
                Text(title)
                    .font(LabTheme.heroFont(26))
                    .foregroundStyle(LabTheme.textPrimary)
                Text("这一屏还在实验室里逐步补齐")
                    .font(LabTheme.subhead)
                    .foregroundStyle(LabTheme.textTertiary)
            }
        }
        .navigationTitle("")
    }
}
