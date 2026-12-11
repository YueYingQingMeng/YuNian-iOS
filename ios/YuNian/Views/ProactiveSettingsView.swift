import SwiftUI

/// 角色主动留言设置（第 277 轮，BACKLOG B11）。
///
/// ## 这一页必须先讲清边界（产品诚信，不是免责声明）
///
/// App 关着的时候**不会**有角色在后台给你发消息 —— iOS 不让 App 常驻，
/// 也没有服务端替你跑模型。这里设的是"角色想对你说的话"：
/// 到点 App 开着就当场说；没开就等下次打开时补上，并明确标注那是补发的。
/// 文案绝不能写成"每天 9 点叫你起床"那种暗示后台推送的说法。
struct ProactiveSettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var scheme

    @State private var companions: [CompanionRepository.Companion] = []
    @State private var rules: [Int64: ProactiveAutomation.Rule] = [:]
    @State private var didLoad = false
    @State private var loadError: String?

    var body: some View {
        let c = YNTheme.palette(scheme)
        List {
            Section {
                Label("App 关着的时候不会有人后台发送消息 —— iOS 不允许。到点没打开，下次打开时补上，并标注原本想说的时间。",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(c.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let loadError {
                Section { Text(loadError).font(.caption).foregroundStyle(c.warning) }
            }
            if didLoad && companions.isEmpty {
                Section {
                    Text("还没有角色。先在通讯录添加一个，再回来设置留言。")
                        .font(.subheadline).foregroundStyle(c.textSecondary)
                }
            }
            ForEach(companions) { companion in
                Section {
                    if let rule = binding(for: companion.id) {
                        Toggle("让「\(companion.name)」主动留言", isOn: rule.enabled)
                        if rules[companion.id]?.enabled == true {
                            DatePicker(
                                "希望的时间",
                                selection: timeBinding(for: companion.id),
                                displayedComponents: .hourAndMinute
                            )
                            TextField("想聊的话题（可留空）", text: rule.topic)
                                .textFieldStyle(.roundedBorder)
                            Text("到点 App 没开就跳过；下次打开时补上这一句。")
                                .font(.caption2).foregroundStyle(c.textTertiary)
                        }
                    }
                } header: {
                    Text(companion.name)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(YNCanvas())
        .navigationTitle("角色主动留言")
        .navigationBarTitleDisplayMode(.inline)
        .task { load() }
    }

    /// 每条规则的绑定：改动即存（不设"保存"按钮，少一步漏保存）。
    private func binding(for id: Int64) -> Binding<ProactiveAutomation.Rule>? {
        guard rules[id] != nil else { return nil }
        return Binding(
            get: { rules[id] ?? ProactiveAutomation.Rule(companionId: id) },
            set: { newValue in
                var next = newValue
                next.companionId = id
                rules[id] = next
                save(next)
            }
        )
    }

    /// DatePicker 用的时间绑定（hh:mm ↔ rule.hour/minute）。
    private func timeBinding(for id: Int64) -> Binding<Date> {
        Binding(
            get: {
                let rule = rules[id] ?? ProactiveAutomation.Rule(companionId: id)
                var comps = DateComponents()
                comps.hour = rule.hour
                comps.minute = rule.minute
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { date in
                guard var rule = rules[id] else { return }
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                let time = ProactiveAutomation.normalizedTime(
                    hour: comps.hour ?? 9, minute: comps.minute ?? 0)
                rule.hour = time.hour
                rule.minute = time.minute
                rules[id] = rule
                save(rule)
            }
        )
    }

    private func load() {
        guard !didLoad else { return }
        guard let repo = environment.apiConfigs else {
            loadError = "设置暂不可读（数据库未就绪），先不改动，避免覆盖已有配置。"
            return
        }
        let all = (try? environment.companions?.fetchAll()) ?? []
        var loaded: [Int64: ProactiveAutomation.Rule] = [:]
        for companion in all {
            loaded[companion.id] = ProactiveAutomation.loadRule(
                companionId: companion.id, from: repo)
        }
        companions = all
        rules = loaded
        didLoad = true
    }

    private func save(_ rule: ProactiveAutomation.Rule) {
        try? ProactiveAutomation.saveRule(rule, to: environment.apiConfigs)
    }
}
