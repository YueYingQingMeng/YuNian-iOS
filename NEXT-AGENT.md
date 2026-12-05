# 交接给下一个 Agent

> 2026-12-06。写这份是因为当前会话要没 Token 了。
> **先读 `HANDOFF.md`（仓库根目录）**，它是常驻的接手说明；这份只讲「现在做到哪、下一步做什么」。

---

## 一、三十秒了解现状

**予念 iOS** —— SwiftUI 伴侣聊天 App，`/Users/coldbreeze/Desktop/YuNian-iOS`，main 分支。

```
最新提交  abcbd11
iOS 测试  767 项全过
Rust 测试 216 项全过
本地关卡  35 项全过
工作区    干净，已推送
```

**验证命令**（三条，都必须过）：

```bash
cd /Users/coldbreeze/Desktop/YuNian-iOS

# 1) 关卡（最快，~70 秒）
python3 ios/Tools/run_all_gates.py                    # 期望：共 35 项，失败 0 项

# 2) Rust
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:$PATH"
cd agent-native && cargo test --quiet                 # 期望：216 passed
cd ..

# 3) iOS
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # ⚠️ 必须
cd ios && xcodegen generate
xcodebuild test -project YuNian.xcodeproj -scheme YuNian \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGNING_ALLOWED=NO                             # 期望：767 passed
```

---

## 二、这一轮在做什么

**任务**：照 Aru（另一个 AI 协作者 App）的 UI/UX 做，并把没做完的功能补完。

用户的原话是「UI/UX 布局和设计仿照 Aru 做」，后来明确：
**「照搬 Aru 的信息层级，不照搬它的配色」**。

**为什么不能照搬配色**（这条很重要，别再问用户第二遍）：
第 260 轮把所有颜色改成了系统语义色（`systemBackground` / `label` 等），
专门解决「自造色板和系统控件打架、看着不像 iOS」的问题。
引入 Aru 的暖粉渐变等于把那个问题请回来。

---

## 三、已完成（7 项）

| # | 项 | 提交 | 一句话 |
|---|---|---|---|
| 1 | Aru 备份导入 | `ada4560` | `.polarisarchive` 完整迁移协作者/对话/记忆/世界书 |
| 2 | 会话行两层层级 | `2ee4eca` | 上排「标题+日期」下排「预览+条数」 |
| 3 | 提示词缓存 | `edecece` | Anthropic `cache_control`，省 90% 前缀成本 |
| 4 | 语义索引构建器 | `c84fe0b` `b790f6f` | 补上一条**断掉**的召回路径 |
| 5 | 聊天「谁答的」 | `6496d80` | 助手回复头下加模型名 |
| 6 | Markdown 渲染 | `f5715cd` | `**粗体**` 不再露星号 |
| 7 | 气泡外观页 | `3420e3b` | Aru 主题页的骨架（材质/圆角/鼓胀/宽度/浮起感） |
| 8 | 页头骨架（16 页） | `d3c5771` `3529f57` | 「副标题 + 大标题」铺到全部二级页 |
| 9 | 左侧抽屉「走廊」 | `abcbd11` | 汉堡菜单，跨 tab 快捷动作 |

---

## 四、**正在做的**：会话列表顶栏对齐 Aru

**这是唯一一件做了一半的事。**

### 现状（截图 `/tmp/t0.png`）

```
[☰][🔍]                    1 个
对话
  小鱼                下午 4:12
  这次几点...          2 条
```

### Aru 的做法

```
[☰]                    [ + | 🔍 ]
对话                       1 段
```

- **汉堡单独在左**（现在它和搜索挤在一起）
- **`+` 新建与搜索合并成右侧一个胶囊**（Aru 就是这么做的）
- 计数从顶栏右侧挪到大标题右侧

### 文件与位置

`ios/YuNian/Views/MainPages.swift`，`ConversationsView` 的 `.toolbar`（约 190-215 行）：

```swift
.toolbar {
    ToolbarItem(placement: .topBarLeading) {   // 汉堡
        Button { ... drawerOpen = true } label: { Image(systemName: "line.3.horizontal") }
    }
    ToolbarItem(placement: .topBarLeading) {   // 搜索 ← 要挪走
        NavigationLink { GlobalSearchView() } label: { Image(systemName: "magnifyingglass") }
    }
    ToolbarItem(placement: .topBarTrailing) {   // 计数 ← 要挪走
        Text("\(rows.count) 个")
    }
}
```

### 怎么改

1. **汉堡**：留在 `.topBarLeading`，去掉旁边的搜索 → 它自然单独在左
2. **`+` 与搜索**：放 `.topBarTrailing`，两个 `ToolbarItem` 相邻会被系统合并成胶囊
   - `+` 的动作：`onSwitchToContacts()`（去通讯录选人，与抽屉里「新建对话」同一个）
   - 搜索：`NavigationLink { GlobalSearchView() }` 原样搬过去
3. **计数**：从 toolbar 拿掉。放到大标题右侧需要自绘页头，
   ⚠️ **这里有个坑**（`HANDOFF.md` 第 7 节有完整记录）：
   第 222 轮自绘过 `YNPageHeader` 放进 `List` 页头，真机上标题被切掉第一个字。
   所以**要么保持 `.navigationTitle("对话")` 不动、计数直接不要**，
   要么用 `YNPageHeader(kicker: "\(rows.count) 个", title: "对话")` 替换
   `.navigationTitle` + `navigationBarTitleDisplayMode(.large)`。

### 验收

- 顶栏变成「汉堡（左）· `+` 与搜索胶囊（右）」
- 点 `+` 跳到通讯录
- 点搜索能进全局搜索
- 767 项测试仍全过，35 关卡仍全过

---

## 五、之后的路线（用户已确认的顺序）

| 顺序 | 项 | 状态 |
|---|---|---|
| 3 | 页头骨架铺满 | ✅ 完成 |
| 1 | 左侧抽屉「走廊」 | ✅ 完成 |
| 2 | 会话列表顶栏 | 🔄 **在做，见上** |

做完这三项，Aru 的 UI/UX 借鉴就告一段落。还剩下的（用户没明确要，别自作主张开始）：

- **主题可调层**里没做的配色部分（染色/晕染）—— 第 260 轮的结论是**不做**，除非用户明确改主意
- Aru 的「群聊 / 工作区 / 小应用（内嵌 Python）」—— 这些是**功能**不是 UI，工作量按周算

---

## 六、必须遵守的约定

1. **改完必须跑 `python3 ios/Tools/run_all_gates.py`**，35 项必须 0 失败
2. **新增测试文件要登记到 `ios/M0-RUNBOOK.md`**（关卡会抓，不登记就失败）
3. **改了 Rust 必须重建框架**：
   ```bash
   export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
   ./scripts/build_agent_ios.sh
   ```
   不加 `DEVELOPER_DIR` 会用 CommandLineTools 的 macOS SDK，报
   `building for 'iOS', but linking in dylib ... built for 'macOS'`
4. **门禁判「不存在的自有类型」时**，加到 `ios/Tools/verify_own_types.py` 的
   `EXTERNAL_ALLOWLIST`，**不是改代码**
5. **提交信息写中文，说清「为什么」**
6. **README 统计会漂移**：提交前 `git add -A` 然后
   `python3 ios/Tools/verify_readme_accounting.py --fix`

---

## 七、这一轮踩过的坑（省得再踩）

| 坑 | 现象 | 根因 |
|---|---|---|
| `UTType(filenameExtension:)` 毁掉文件选择器 | 文件就在「我的 iPhone」里，一个都不显示 | 未注册扩展名返回动态类型，选择器不认；改用 `.item` |
| 工具栏浮在抽屉上 | 抽屉打开了但汉堡/底栏压在它上面 | 导航栏与 tabBar 都是 chrome，`zIndex` 管不到；两边都要 `.toolbar(...hidden)` |
| 抽屉里的 `NavigationLink` 点了没反应 | — | 抽屉在导航栈外层的 ZStack 里；用 `navigationDestination(item:)` |
| `agent_dispatch_log.sessionId` 不是 turnId | 元信息永远不显示，**也不报错** | 那列存的是 companionId；turnId 在 `dispatchId` |
| `Text(_:)` 不解析 Markdown | `**粗体**` 原样显示星号 | 用 `AttributedString(markdown:)` + `.inlineOnlyPreservingWhitespace` |
| 预览计数与取数口径不一致 | 说「4 条」实际导 3 条 | 计数 SQL 少了 `TRIM(content) != ''` |
| 缺键默认开会把 Android 的请求改掉 | — | 引擎是两端共用的；新键必须「缺键 = 关闭」 |
| `content` 列没查出来 | 搜索结果正文恒为空串 | `searchHot` 的 SELECT 漏了这一列 |

---

## 八、环境

```bash
# 模拟器
UDID=9C26A41F-C6BB-4E3B-8341-4732157EBD31   # iPhone 18 Pro
xcrun simctl boot $UDID
xcrun simctl io $UDID screenshot /tmp/x.png

# idb（点击/滑动）
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # ⚠️ 必须
idb_companion --udid $UDID &        # 后台启动
idb connect localhost 10882
idb ui tap 197 400 --udid $UDID
idb ui swipe 200 700 200 250 --duration 0.4 --udid $UDID
```

**踩过**：
- `idb_companion` 不加 `DEVELOPER_DIR` 会报 `Failed to resolve the Xcode developer directory`
- 模拟器容器 UUID 每次重装 App 都会变，查数据库要用 `find`：
  ```bash
  DB=$(find ~/Library/Developer/CoreSimulator/Devices/$UDID/data/Containers/Data/Application \
       -name 'yunian_database' -not -path '*/tmp/*' | head -1)
  ```

---

## 九、Aru 参考资料

`/Users/coldbreeze/Dev/Aru-study/`（2.6GB，**不要提交进仓库**）

| 要看什么 | 去哪 |
|---|---|
| Aru 的 UI 截图 | `screenshots/device/*.png`（91 张） |
| 会话列表长什么样 | `screenshots/device/ref-07-convlist.png` |
| 聊天页 | `screenshots/device/chat-01.png`、`chat-live.png` |
| 主题页 | `screenshots/device/ref-13-bubble.png` |
| 真机备份数据 | `真机数据-1.8.2-20261205/` |
| 对照功能清单 | `docs/11-对照YuNian-iOS可落地清单.md`（**⚠️ 已过期**，P0/P1 全做完了） |
| 上下文账本实测 | `docs/62-真机数据实证-上下文账本与召回机制.md` |

**合规边界**（`docs/ARU-REFERENCE.md` §5）：
- 不搬 Aru 的配色与视觉资源
- 不抄它的 9,507 条文案原文
- 不把文档集 / IPA 提交进仓库

---

## 十、第一件事做什么

1. 跑那三条验证命令，确认基线是绿的
2. 读 `ios/YuNian/Views/MainPages.swift` 的 `.toolbar`（约 190 行）
3. 按第四节改顶栏
4. 跑测试与关卡，提交

**有疑问就问用户，不要自己扩大范围。**
上一轮我一开始只在补零碎，被用户提醒了两次「我不是让你借鉴 Aru 的 UI/UX 吗」——
用户要的是**成体系的改造**，不是东一榔头西一棒子。
