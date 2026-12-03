import SwiftUI

/// 设计实验室 —— 独立的视觉验证 App。
///
/// ## 为什么单独建一个 target
/// 生产 App（`YuNian`）已经有 600+ 测试、数据库、Rust 引擎、几十个页面。
/// 在里面改视觉，每次都要跑全套测试、担心碰坏逻辑。
/// 这里**只有视觉**：假数据、真 SwiftUI、真系统组件 ——
/// 装到模拟器里点，手感就是最终效果。
///
/// ## 原则
/// - 只用系统组件与系统语义色（除品牌 tint）
/// - 用细节建立识别度，不用装饰
/// - 所有页面共用 `LabTheme`，改一处全局生效
@main
struct YuNianDesignLabApp: App {
    var body: some Scene {
        WindowGroup {
            LabRootView()
        }
    }
}

// MARK: - 主题

/// 实验室的设计 token。
///
/// 与生产代码 `YNTheme` 同构，但这里可以快速试错。
enum LabTheme {
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.66, green: 0.55, blue: 0.98, alpha: 1)
            : UIColor(red: 0.49, green: 0.36, blue: 0.90, alpha: 1)
    })

    /// 角色专属色：同一角色永远同色（名字哈希 → 稳定色相）。
    ///
    /// 这是唯一偏离"纯系统"的地方 —— 陪伴产品需要"每个角色不一样"。
    static func characterColor(_ name: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.16, green: 0.62, blue: 0.56),  // 青绿
            Color(red: 0.82, green: 0.42, blue: 0.52),  // 玫瑰
            Color(red: 0.45, green: 0.42, blue: 0.78),  // 靛紫
            Color(red: 0.80, green: 0.55, blue: 0.25),  // 琥珀
        ]
        let hash = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[abs(hash) % palette.count]
    }

    /// 时段问候 —— App 对用户的问候，不伪装角色在线。
    static func timeGreeting(_ date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<11:  return "早安"
        case 11..<18: return "在的"
        case 18..<23: return "晚上好"
        default:      return "还没睡呀"
        }
    }

    /// 是否深夜（用于极淡的氛围色）。
    static func isLateNight(_ date: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour >= 23 || hour < 5
    }
}

// MARK: - 数据

struct LabMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isFromUser: Bool
    let timestamp: Date
    var kind: Kind = .text

    enum Kind { case text, image, voice }
}

struct LabConversation: Identifiable {
    let id = UUID()
    let name: String
    let preview: String
    let timestamp: Date
    var unread: Bool = false
    var pinned: Bool = false
    var messages: [LabMessage] = []
}

@MainActor
final class LabStore: ObservableObject {
    @Published var conversations: [LabConversation] = [
        LabConversation(
            name: "小鱼",
            preview: "我：[语音]",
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
            preview: "还没有聊天记录，开始聊天吧",
            timestamp: Date().addingTimeInterval(-172800),
            messages: []
        ),
    ]
}

// MARK: - 根视图

struct LabRootView: View {
    @StateObject private var store = LabStore()
    /// 调试：`YN_LAB_SCREEN=chat` 启动时直接进第一段对话。
    /// 模拟器的 idb 点击不稳定，这个开关让截图不依赖手势。
    @State private var autoPath: [UUID] = {
        let env = ProcessInfo.processInfo.environment["YN_LAB_SCREEN"]
        let convs = LabStore().conversations
        if env == "chat", let first = convs.first { return [first.id] }
        if env == "empty", let third = convs.last { return [third.id] }
        return []
    }()

    var body: some View {
        TabView {
            NavigationStack(path: $autoPath) {
                LabConversationListView(store: store)
                    .navigationDestination(for: UUID.self) { id in
                        if let conv = store.conversations.first(where: { $0.id == id }) {
                            LabChatView(conversation: conv)
                        }
                    }
            }
            .tabItem { Label("消息", systemImage: "bubble.left.and.bubble.right") }

            NavigationStack {
                LabPlaceholderPage(title: "通讯录", icon: "person.2")
            }
            .tabItem { Label("通讯录", systemImage: "person.2") }

            NavigationStack {
                LabPlaceholderPage(title: "我", icon: "person.crop.circle")
            }
            .tabItem { Label("我", systemImage: "person.crop.circle") }
        }
        .tint(LabTheme.accent)
    }
}

struct LabPlaceholderPage: View {
    let title: String
    let icon: String

    var body: some View {
        ContentUnavailableView(
            title,
            systemImage: icon,
            description: Text("这一屏还在设计实验室里逐步补齐")
        )
        .navigationTitle(title)
    }
}
