# 予念 iOS · 当前进度与接手说明

> **这份文档是给「对话记录丢失后接手的 AI」看的。**
> 最后更新：2026-12-04
> 如果你是新接手的助手，**先读这一份**，再按「快速验证」跑一遍确认基线。

---

## 0. 三十秒了解现状

**予念**是一个 iOS 伴侣聊天 App（SwiftUI + 共用 Rust 引擎）。
已经能编译、能跑、能装模拟器。功能基本齐全，剩下几项有硬阻塞。

| 项 | 状态 |
|---|---|
| 仓库 | `github.com/YueYingQingMeng/YuNian-iOS`，main 分支 |
| 最新提交 | `0c85bf6` |
| 构建 | ✅ 模拟器 + 真机（无签名）都通过 |
| Rust 测试 | 214 项全过 |
| iOS 测试 | 676 项全过 |
| 本地关卡 | 35 项全过 |
| CI | 4 个 job（最近一次全绿） |

**不要做的事**：
- 不要再用 xtool / WSL（已迁到原生 Mac + Xcode）
- 不要改 `core/`、`feature/`（Android 侧，只读）
- 不要改 DB schema（与 Android Room 共用）
- 不要给 `PromptOrchestratorOptions` 加字段（UniFFI Record，ABI break）

---

## 1. 快速验证（5 分钟）

```bash
cd /Users/coldbreeze/Desktop/YuNian-iOS

# 1) 关卡（最快，先跑这个）
python3 ios/Tools/run_all_gates.py          # 期望：35 项 0 失败

# 2) Rust
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:$PATH"
cd agent-native && cargo test --quiet       # 期望：214 passed
cd ..
export PATH="$HOME/.cargo/bin:$PATH"

# 3) 构建 + 测试
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd ios && xcodegen generate
xcodebuild test -project YuNian.xcodeproj -scheme YuNian \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGNING_ALLOWED=NO                   # 期望：676 passed
```

### 环境注意

- `xcode-select` 指向 CommandLineTools，**必须用 `DEVELOPER_DIR` 绕开**
- Xcode 27 默认不带模拟器 runtime，需 `xcodebuild -downloadPlatform iOS`（8.3GB）
- 模拟器 GUI 是 `DeviceHub.app`（不是 Simulator.app）：
  `/Applications/Xcode.app/Contents/Applications/DeviceHub.app`
- idb 点击/滑动/输入失效时：
  `defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool true` 后重启模拟器
- idb 启动：`idb_companion --udid <UDID> &`，然后 `idb connect localhost 10882`
- 主页面 tab 坐标（402pt 宽）：「消息」x≈111 ·「通讯录」x≈201 ·「我」x≈292
- **滚动起点别用 y>700**，会触发回主屏手势
- 改了 Rust 必须跑 `./scripts/build_agent_ios.sh` 重建框架

---

## 2. 最近两轮做了什么

### 2026-12-04（本轮）

| 项 | 内容 | 提交 |
|---|---|---|
| **构建修复** | 误提交的 vim 交换文件 `.MainPages.swift.swp` 被 XcodeGen 当资源加入 target，导致 `CpResource ... No such file` 构建失败。已从版本控制移除，并给 `.gitignore` 补 `*.swp` / `*.swo` / `*~` / `.DS_Store` | `0c85bf6` |

### 2026-12-03

| 项 | 内容 | 提交 |
|---|---|---|
| **B13 病娇模式** | Rust 侧加 `yandere_suffix`，在 system prompt 注入【关系倾向】块。**之前只标「Android 有 iOS 未实现」，实际 Rust 根本没消费这个键** | `fab553b` |
| **C3 快捷指令** | `SendMessageIntent`「跟角色说句话」，不打开 App 直接发 | `766db9b` |
| **用户发表情** | `sendSticker` 早就实现但**没有 UI 调用**——AI 能发表情、用户不能。补了选择器 | `acef97e` |
| **全局消息搜索** | 之前两边都搜不到「上周说的那句话」。走 FTS 全库搜 | `47c3abe` |
| **B16 删除会话** | 连角色一起删；先清消息再删角色（无级联删除，反序会留孤儿行） | `341f5ba` |
| **E5 新关卡** | `verify_decoration_layout.py` 拦 >400pt 固定 frame（当初撑爆 520pt 的事故） | `48145fa` |

### 修掉的真实 bug

| 问题 | 根因 |
|---|---|
| **头像从来没渲染过** | `scaledToFill` 写在 `frame` 之前，图片按 1080×1033 撑开后被裁掉。日志全正常，只有截图能发现 |
| **语音消息预览是空白** | 最后一条是 AUDIO 时 `content` 为空串，列表显示空白。补了类型标签 `[语音]` |
| **列表行高不齐** | 没有时间戳的行右列只有 10pt 蓝点，整行矮一截 |
| **聊天空态挤在上部** | 用 `padding(.top: 18%)`，系统空态应垂直居中 |
| **浅色模式导航栏是黑的** | `.toolbarColorScheme(.dark)` 写死，不区分外观 |

### 文档纠错

- **E3（CI 产出 IPA）其实早就做完了**，workflow 一直在上传，只是 BACKLOG 没勾
- **`ChatViewModel.Capabilities` 是过时声明**：`voiceMessage`/`retry`/`quote` 标着 `false`，但那三个功能第 246/247/252 轮就实现了。已删除

---

## 3. UI 现状（重要，状态已变）

### 现行代码 = 系统语义色方案（第 260 轮）

`ios/YuNian/Theme/YNTheme.swift` 已改成**系统语义色映射**：
`systemBackground` / `label` / `separator` / `systemRed`……浅色深色由系统切换。
唯一自定义是 `tint`（品牌紫罗兰 `#7C5CE6`）。
`ios/DESIGN.md` 第 0 节「现行方针」记录了这个决定，并列出**已废弃**的暖夜画布等做法。

### 新 UI 原型（未落地）

用户 2026-12-03 要求用 Open Design 重新做一套**苹果原生风格**的界面。

**第一版「晨雾信笺」已作废**（用户反馈：自造编辑设计语言，不是苹果原生）。
**第二版 `yunian-native-ui` 已完成**，按 `/tmp/yunian-native-ui-prompt.md` 的要求做：

- 纯系统组件：`NavigationStack` + `.largeTitle`、`TabView`、`List(.insetGrouped)`、
  `.searchable`、`.sheet`、`.alert`、SF Symbols、系统字体、系统语义色
- 唯一自定义：`tint #7C5CE6`
- 20 个主屏：messages / contacts / me / chat / character / memory / worldbook /
  skills / stickers / channels / routes / language / appearance / notifications /
  connections / data / diagnostics / ledger / about / tokens（设计 token 页）
- 5 个子屏：`channel-edit` / `char-edit` / `entry-edit` / `image-gen` / `skill-detail`
  （合计 25 屏，均可在原型里点通）

**文件位置**：
`~/Library/Application Support/Open Design/namespaces/release-stable/data/projects/yunian-native-ui/index.html`
（238KB 单文件，2026-12-03 19:20 最后修改；旧版 `yunian-new-ui/` 是作废的那套，保留备查）

**⚠️ 尚未落 SwiftUI。** 落地方向已经明确（系统组件方案与现有 `DESIGN.md` 第 0 节一致），
所以移植主要是**按原型补齐页面结构与细节**，不是推翻重来。

**已核对原型是否符合要求**（2026-12-04 抽查 `index.html`）：

| 检查 | 结果 |
|---|---|
| `NavigationStack` / `.largeTitle` / `.insetGrouped` | ✅ 分别出现 7 / 5 / 24 次 |
| `.searchable` / `.presentationDetents` | ✅ 6 / 3 次 |
| 唯一自定义色 | ✅ `--tint: #7C5CE6` |
| 衬线字体 | ✅ 无（`serif` 只出现在 `sans-serif` 里） |
| 渐变 / 玻璃 | ✅ 无（`gradient` 全在 iPhone 外壳的金属质感上，`glass` 全是 `magnifyingglass` 图标名） |

移植时按上表核对，不要引入原型里没有的装饰。

### 设计实验室（旧，可忽略）

`ios/YuNianDesignLab/` 是独立 target，不影响生产代码。
启动：`xcrun simctl launch "iPhone 18 Pro" com.bb0813.yunian.designlab`

---

## 4. 剩余未完成项（全部有硬阻塞）

| 项 | 阻塞原因 | 能不能解 |
|---|---|---|
| **B4 语音通话** | 需要实时音频流 + 流式 TTS，引擎侧要改 | 需大工程 |
| **B5 群聊** | 引擎需支持多角色轮转；共享 Record 不能加字段 | 需大工程 |
| **B10 MCP 设置** | Android 的配置格式源码**不在本仓库** | 需用户提供 |
| **B11 自动化** | iOS 无法后台跑模型，「角色主动发消息」做不到 | 只能「打开 App 时补发」 |
| **C2 桌面小组件** | 需要 App Group（免费签名不支持） | 用户已说不管 |
| **C5 分享扩展** | 同上 | 用户已说不管 |
| **C6 iCloud 备份** | 需要付费 entitlement | 用户已说不管 |

---

## 5. 代码地图（改什么去哪）

| 想改 | 文件 |
|---|---|
| 聊天页 UI | `ios/YuNian/Views/ChatView.swift`（1600+ 行，最大） |
| 聊天状态机 | `ios/YuNian/Views/ChatViewModel.swift` |
| Agent 会话 | `ios/YuNian/Agent/ChatSession.swift` |
| Rust 引擎入口 | `agent-native/src/agent.rs` |
| 提示词组装 | `agent-native/src/prompt_orchestrator.rs` |
| 主题 token | `ios/YuNian/Theme/YNTheme.swift`（系统语义色） |
| 数据库 schema | `ios/YuNian/Data/Schema/YuNianSchema.swift`（**禁区**） |
| 待办 | `ios/BACKLOG.md` |
| 功能清单 | `ios/FEATURES.md`（末尾有「验证记录」） |
| 设计规范 | `ios/DESIGN.md` + `ios/APPLE-HIG-DATA.md` |
| 本地关卡 | `ios/Tools/verify_*.py`（35 个关卡） |
| 新 UI 原型 | Open Design `yunian-native-ui/index.html` |

---

## 6. 工作约定（必须遵守）

1. **改完跑 `python3 ios/Tools/run_all_gates.py`**，35 项必须 0 失败
2. **改了 Rust 必须重建**：`./scripts/build_agent_ios.sh`
3. **新增测试文件要登记到 `ios/M0-RUNBOOK.md`**（关卡会抓）
4. **README 统计会漂移**：提交前跑 `python3 ios/Tools/verify_readme_accounting.py --fix`
   （必须先 `git add` 新文件，否则统计与 CI 不一致）
5. **提交信息写中文，说清「为什么」**
6. **新增系统框架类型**被关卡判成「不存在的自有类型」时，
   加到 `ios/Tools/verify_own_types.py` 的 `EXTERNAL_ALLOWLIST`，不是改代码
7. **新增源码根目录**（如新的 extension target）要加进
   `verify_own_types.py` 的 `BUSINESS_DIRS`

---

## 7. 已知的坑（都踩过，别再踩）

### UI / SwiftUI
- **输入栏不能放 `safeAreaBar`**：那里裸按钮收不到点击
- **一个视图只能挂一个 `.sheet`**：多个时只有一个可靠呈现
- **SwiftUI 类型推断会超时**：复杂表达式先在闭包里算成 `let`，或抽成 `@ViewBuilder` 方法
- **`ZStack` 按最大子视图定尺寸**：装饰层用 `.overlay`/`.background`，不要做兄弟 `ZStack`
- **`.searchable` 的搜索框改不了颜色**：它是 UIKit 控件，SwiftUI 修饰符碰不到内部；
  用 appearance proxy 会连带影响导航栏（试过，把标题弄没了）
- **头像放 `HStack` 里会被气泡宽度挤掉**：用 `overlay` + `offset`
- **`scaledToFill` 必须在 `frame` 之后**：否则按原始尺寸撑开再被裁，头像会完全看不见
- **Live Activity 的 extension 在 Debug 下必须关 `ENABLE_DEBUG_DYLIB`**：
  否则 chronod 拉不起来，日志只有 `launch failed`，App 侧却一切正常
- **WidgetKit extension 必须有自己图标**，否则系统静默杀进程

### 数据
- **消息 type 必须大写**（`TEXT`/`IMAGE`/`REASONING`/`AUDIO`/`VIDEO`）
- **`conversation_summary` 表 iOS 侧没人写**：列表直接联表查 messages
- **`messages` 对 `companions` 没有级联删除**：删角色前必须显式清消息
- **`settings_json` 的键必须 snake_case**：写错不报错，静默读不到
- **Rust 的 `setting_str()` 只读字符串**：下发 Bool 会读不到
- **往 `unified_memories` 插测试数据必须填对 `deviceId`**（可从 App 里用 LLDB 读）

### 构建
- **`Cargo.toml` 的 `strip` 必须是 `"debuginfo"`**：`true` 会让绑定为空
- **模拟器架构**：xcframework 只有 arm64，`project.yml` 已设
  `EXCLUDED_ARCHS[sdk=iphonesimulator*]: x86_64`
- **编辑器临时文件绝不能提交**：`.swp` 会被 XcodeGen 当资源，导致构建失败
  （已加 `.gitignore`，但 `git add -A` 前仍要留意）
- **Keychain 在模拟器需要 ad-hoc 签名 + entitlements**，否则 `-34018` 保存失败

---

## 8. 下一步建议

用户没有指定方向时，按这个顺序：

1. **问用户哪里用起来有问题**——比自己找效率高
2. **把 `yunian-native-ui` 原型落成 SwiftUI**——方向已明确（系统组件），
   与现有 `DESIGN.md` 第 0 节一致，属于补齐细节而非推翻
3. **质量加固**：补关键路径测试、检查错误提示、找数据一致性问题

**不要**在没有明确需求时大改架构。
**不要**再从零做一版新 UI —— 方向已经定了，是苹果原生。
