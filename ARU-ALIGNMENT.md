# Aru 对齐矩阵 —— 以 Aru 为基准的功能与交互盘点

> 2026-12-06。用户要求：「以 Aru 的基础来增删改查我们的功能和完整的交互设计」。
>
> 这份文档是**依据**，不是计划书。每一项都标了予念的现状与差距，
> 决定做什么时从这张表里挑，不凭印象。

---

## 0. 量级对比

| | Aru | 予念 |
|---|---|---|
| 界面文案条数 | 9,507 | 约 600（估） |
| 一级模块 | 101 | 11 个功能域 |
| 数据表 | 256 | 32 |
| 设置分区 | 68 | 约 25 个入口 |
| Swift 视图文件 | 145+ | 43 |

**结论**：Aru 的复杂度重心在**设置与能力管理**（`settings.*` 2,613 条，`chat.*` 只有 781 条）。
予念反过来 —— 聊天做得比较完整，设置与能力面薄。

---

## 1. 已有且做得够用（不动）

| 功能 | 予念实现 | 对照 Aru |
|---|---|---|
| 聊天（流式/思考/工具调用） | `ChatView` 1600 行 | 持平 |
| 上下文账本 | `ContextLedger` + `ContextLedgerView` | 持平（Aru 有更细的分段，予念够用） |
| 记忆（条目 + 召回） | `MemoryRepository` + `memory_selector.rs` | 持平 |
| 语义索引 | `MemoryIndexService`（本轮新增） | 持平 |
| 世界书 | `WorldbookLibraryView` 1192 行 | 持平 |
| 角色卡导入导出 | `CharacterCardImporter/Exporter` | 持平 |
| 表情包 | `StickerLibraryView` | 持平 |
| 生图 | `ImageGenClient` | 持平 |
| 技能 | `SkillLibraryView` | 持平 |
| 供应商 + 多线路 | `ChannelConfigView` + `FeatureRouteView` | 持平 |
| 系统连接 | `SystemConnectionsView` | 持平 |
| 诊断 / 用量 | `DiagnosticsView` / `UsageStatsView` | 持平 |
| 备份（自有格式） | `BackupExporter/Importer` | 持平 |
| **从别的 App 导入** | `ConversationImporter` + `AruBackup`（本轮新增） | **Aru 没有这条**（只有 ChatGPT/Claude 转换器） |

---

## 2. 有数据层、缺界面（**最该先做**）

这些是「做了立刻能用」的，不需要改引擎、不需要改 schema。

### 2.1 群聊 —— 差距最大的一项

| | 现状 | 缺什么 |
|---|---|---|
| schema | `chat_groups` 表在（`name` / `avatarUrl` / `companionIds`） | — |
| 会话类型 | `ConversationType.group` 在 | — |
| 记忆 scope | `GROUP` 在，`AgentStores` 已按它分流 | — |
| 引擎 | `group_id` + `companion_name_map_json` + `system_prompt` 覆盖 | **没有多角色轮转** —— `run_turn` 只收一个 `companion_id` |
| 界面 | **完全没有** | 群列表、建群、群聊页、成员管理 |

**关键判断**：引擎不支持"一轮里多个角色依次发言"，所以轮转要在 **iOS 侧编排**：
用户发一句 → 依次给每个角色调一次 `run_turn`（各自带不同的 `companion_id`，
但 `group_id` 相同、`companion_name_map_json` 带全体成员）。
这样每个角色都能看到"群聊成员"和之前所有发言。

⚠️ 不能改 `PromptOrchestratorOptions`（UniFFI Record，跨端共享）。

### 2.2 日记

`schema=4 代码引用=1` —— 表在、备份会带、**没有任何界面**。
Aru 有 `polaris.diary`（4 条）。予念可以先不做（Aru 这块也很薄）。

### 2.3 用不上的表（删或留着）

| 表 | 引用 | 判断 |
|---|---|---|
| `quiz_questions` | 0 | 安卓端的功能，iOS 没做。**留着**（schema 共享，删了会让备份不兼容） |
| `keywords` | 0 | 同上 |
| `delegation_records` | 0 | 同上 |
| `event_ledger` | 0 | 同上 |

**结论：这些表不删。** schema 与 Android 共用，删表是破坏性变更。

---

## 3. 完全没有（按价值排序）

| # | 功能 | Aru 参照 | 工作量 | 依赖 |
|---|---|---|---|---|
| 1 | **群聊** | `group`(167) / `room`(36) / `residence`(147) | 大 | 引擎不改，iOS 编排轮转 |
| 2 | **语音通话** | `call`(67) | 大 | 实时音频 + 流式 TTS，引擎要改 |
| 3 | **MCP 设置** | `mcp`(216) | 中 | 需要 Android 的配置格式（不在本仓库） |
| 4 | **自动化/主动消息** | `proactive`(14) / `backgroundGeneration`(13) | 大 | iOS 无后台常驻，只能"打开时补发" |
| 5 | **工作区/桌面/卡片** | `workspace`(180) / `desktop`(98) / `card`(100) | **极大** | Aru 内嵌 Pyodide 跑 Python |
| 6 | **小应用** | `miniApp`(31) | 极大 | 同上 |
| 7 | **内置帮助** | `guide`(267，`article` 226) | 中 | 纯文案，无技术风险 |
| 8 | **反馈** | `feedback`(68) | 小 | — |
| 9 | **桌面小组件** | — | 中 | App Group（免费签名不支持，用户已说不管） |
| 10 | **分享扩展** | `share`(5) | 中 | 同上 |
| 11 | **iCloud 备份** | `remote_backup_vault` | 中 | 付费 entitlement |

---

## 4. 交互设计层面（这一轮已经对齐的）

| Aru 的做法 | 予念现状 |
|---|---|
| 会话列表两层层级（标题+日期 / 预览+条数） | ✅ `2ee4eca` |
| 顶栏：汉堡在左、`+` 与搜索合并胶囊 | ✅ `2089610` |
| 左侧抽屉「走廊」 | ✅ `abcbd11` |
| 二级页「副标题 + 大标题」 | ✅ `d3c5771` `3529f57` |
| 主题页（材质/圆角/鼓胀/宽度/浮起感 + 实时预览） | ✅ `3420e3b` |
| 助手回复头「谁答的」 | ✅ `6496d80` |
| 待机显示「最近活跃 X」 | ✅ `bcff5f7` |

**没对齐的交互**：

| Aru | 予念 |
|---|---|
| 协作者页 6 行入口（指令/主题/主动/世界书/记忆/对话回顾） | 予念有「角色页」但入口更少 |
| 抽屉里「协作�者列表每人带 N 个对话」 | ✅ 已对齐 |
| 设置页 68 分区 | 予念约 25 |

---

## 5. 建议的推进顺序

**第 1 步：群聊**（唯一"有数据层但没界面"的大功能）

理由：
- 数据层、记忆 scope、引擎原语（`group_id` / `companion_name_map_json`）都在
- 不需要改 schema、不需要改 UniFFI Record
- 用户明确说「都要」

技术方案（iOS 侧编排轮转）：
```
用户发言
  → 写入 group 会话
  → for 每个成员（按顺序或随机）:
        run_turn(companion_id: 成员, group_id: 群, 
                 companion_name_map_json: 全体成员,
                 history_json: 包含之前所有成员的发言)
  → 每条回复写入 group 会话
```

**第 2 步：内置帮助**（`guide` 267 条）——纯文案，无技术风险，但用户价值高。

**第 3 步**：语音通话 / MCP / 自动化 —— 这三项都有硬阻塞，要逐项和用户确认。

---

## 6. 不要做的事

1. **不要改 schema** —— 与 Android 共用，加表/删表会让备份不兼容
2. **不要给 `PromptOrchestratorOptions` 加字段** —— UniFFI Record，ABI 变更
3. **不要照搬 Aru 的配色** —— 第 260 轮的结论（系统语义色）
4. **不要在 iOS 上做 Pyodide 小应用** —— 那是另一个量级的工程
