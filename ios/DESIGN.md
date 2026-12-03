# 予念 iOS · 设计系统

> **这份文档对代码有约束力。** 与它冲突的实现一律视为 bug。
> 修改本文件 = 修改设计决策，必须连同 CHANGELOG 一起提交。

---

## 0. 现行方针（第 260 轮起）

> **用系统组件，不自绘。**

iOS 的质感来自系统本身：列表的惯性滚动、分隔线、材质、动态字体、
触感反馈、无障碍适配。这些自绘永远追不上，而且在系统底色上很容易显脏。

### 三条硬规则

1. **能用系统组件就不自绘。** 列表 `List(.insetGrouped)`、导航 `NavigationStack`、
   标签 `TabView`、搜索 `.searchable`、弹层 `.sheet`、确认 `.alert`。
2. **颜色用系统语义色。** `systemGroupedBackground` / `label` / `separator` /
   `systemRed`…… 浅色深色由系统切换，不维护两套手写值。
3. **唯一自定义是品牌 tint。** 只用于可点元素、选中态、主按钮。

### 被废弃的做法（不要再引入）

| 已废弃 | 原因 |
|---|---|
| 暖夜画布（渐变 + 双光源 + 颗粒） | 系统 App 没有画布；渐变与系统底色混色发脏 |
| 手写两套色板（紫罗兰 + 蜜琥珀） | 与系统控件并置必然"不像 iOS" |
| 圆角方形头像 + 径向光晕 | 系统用圆形头像，无光晕 |
| 空态的渐变圆形光晕 | 系统用大号 SF Symbol + hierarchical |
| 行内胶囊状态标签 | 胶囊留给真正的按钮；标签用 `.quaternary` + 4pt 圆角 |
| 把卡片色降透明度当次要块 | 叠在系统底色上混出脏色，应用 `tertiarySystemFill` |
| 自定义投影做层次 | 系统靠 `systemGroupedBackground` 与卡片色差分层次 |

---

## 1. 色彩

### 1.1 系统语义色映射

| 用途 | 系统色 |
|---|---|
| 页面底色 | `systemGroupedBackground` |
| 卡片 / 行 / 气泡底 | `secondarySystemGroupedBackground` |
| 面中之面 | `tertiarySystemGroupedBackground` |
| 分隔线 | `separator` |
| 主文字 | `label` |
| 次级文字 | `secondaryLabel` |
| 三级文字 | `tertiaryLabel` |
| 次要块填充 | `tertiarySystemFill` |
| 成功 / 警告 / 危险 | `systemGreen` / `systemOrange` / `systemRed` |

**全部由 `UIColor` 动态解析**：浅色、深色、增强对比度、降低透明度
都由系统处理，代码里不判断 `colorScheme`。

### 1.2 品牌色

| token | 浅色 | 深色 | 用途 |
|---|---|---|---|
| `brandAccent` | `#7C5CE6` | `#A98CFA` | 可点元素、选中态、主按钮、用户气泡 |

深色下提亮一档 —— 同一饱和度在深底上会显得发暗。

### 1.3 对比度

系统语义色已按 Apple 的对比度标准校准（正文 ≥ 4.5:1）。
自定义的 tint 在浅色下对白字约 5.7:1，达标。

**状态不得只靠颜色传达**（HIG）：未读 = 蓝点 + 名字加粗；
错误 = 红色 + 图标 + 文字。

---

## 2. 字体

全部使用**系统语义字号**（HIG 原文数据，见 `APPLE-HIG-DATA.md`）：

| 样式 | 字号 / 行高 | 字重 |
|---|---|---|
| Large Title | 34 / 41 | Regular（强调 Bold） |
| Title 1 | 28 / 34 | Regular |
| Title 2 | 22 / 28 | Regular |
| Title 3 | 20 / 25 | Regular |
| Headline | 17 / 22 | **Semibold** |
| Body | 17 / 22 | Regular |
| Callout | 16 / 21 | Regular |
| Subhead | 15 / 20 | Regular |
| Footnote | 13 / 18 | Regular |
| Caption 1 | 12 / 16 | Regular |
| Caption 2 | 11 / 13 | Regular |

**规则**
- iOS 正文默认 17pt，最小 11pt。
- **禁止 Light / Thin / UltraLight**（HIG："In general, avoid light font weights."）。
- 层级靠**字重 + 字号 + 颜色**三者配合，不只靠颜色。
- 动态字体自动生效；大字号下改纵向堆叠、减少列数、保持层级。

---

## 3. 布局与间距

### 3.1 间距（4pt 基网）

| token | 值 | 用途 |
|---|---|---|
| `xs` | 4 | 图标与紧邻文字 |
| `sm` | 8 | 同组元素 |
| `md` | 12 | 行内边距 |
| `lg` | 16 | 页面左右边距 |
| `xl` | 20 | 卡片内边距 |
| `xxl` | 28 | 区块之间 |
| `section` | 40 | 大区块之间 |

### 3.2 圆角

| token | 值 | 用途 |
|---|---|---|
| `container` | 10 | 卡片、弹层（与系统 insetGrouped 一致） |
| `button` | 12 | 主按钮 |
| `search` | 10 | 搜索框 |
| `bubble` | 18 | 聊天气泡 |
| `bubbleTail` | 5 | 气泡尾巴角 |
| `notice` | 12 | 内联提示块 |
| `composer` | 20 | 输入框 |

**卡片圆角不超过 16**；所有圆角用 `.continuous`。

### 3.3 命中区

**44×44pt 最小**（HIG）。裸图标按钮必须加 `.contentShape(Rectangle())`，
否则命中区只有图标本身。

---

## 4. 材质

**内容层禁止玻璃**（HIG："Don't use Liquid Glass in the content layer."）。

| 层 | 允许的材质 |
|---|---|
| 导航栏 / 标签栏 | 系统自动（Liquid Glass） |
| 输入栏 | `.bar` 材质 + 顶部 0.5pt `separator` |
| 内容层（列表、卡片、气泡） | 实色（系统语义色） |

`.bar` 会随下方内容做模糊，并自动响应 Reduce Transparency ——
自绘半透明色块做不到这一点。

---

## 5. 组件对照

| 场景 | 系统组件 |
|---|---|
| 设置页 / 会话列表 | `List` + `.listStyle(.insetGrouped)` |
| 页面标题 | `.navigationTitle` + `.large`（系统 34pt，滚动折叠） |
| 搜索 | `.searchable` |
| 弹层 | `.sheet` + `.presentationDetents` |
| 确认 | `.alert` / `.confirmationDialog` |
| 空态 | `ContentUnavailableView` 或大号 SF Symbol + hierarchical |
| 加载 | `ProgressView` |
| 开关 | `Toggle`（系统 51×31） |
| 选择 | `Picker`（`.segmented` 高 32pt） |
| 图标 | 只用 SF Symbols，随字号缩放 |

### 5.1 聊天页（唯一自绘的部分）

| 元素 | 做法 |
|---|---|
| 用户气泡 | 品牌 tint 底 + 白字 |
| 角色气泡 | `secondarySystemGroupedBackground` 底 + `label` 字 |
| 气泡圆角 | 18，尾巴角 5（仅同组最后一条） |
| 气泡最大宽度 | 约屏宽 75% |
| 思考过程 | `tertiarySystemFill` 底 + `.caption` + `tertiaryLabel` |
| 输入栏 | `.bar` 材质 + 顶部分隔线 |

---

## 6. 动效

| 场景 | 曲线 |
|---|---|
| 状态切换 | `spring(response: 0.35, dampingFraction: 0.85)` |
| 元素进出 | `easeOut(0.25)` |
| 列表入场 | 只给首屏第一组，步进 0.03s，上限 0.24s |

**尊重 Reduce Motion**：为真时改为交叉淡入或直接终态。

---

## 7. 屏幕清单与验收

每一屏都要过这张表：

- [ ] 用系统组件，没有自绘列表/卡片/按钮
- [ ] 颜色全部来自系统语义色（除品牌 tint）
- [ ] 字号用语义字号，无固定 `Font.system(size:)` 排正文
- [ ] 命中区 ≥ 44pt
- [ ] 深色模式正常（不是把浅色反相）
- [ ] 大字号下布局不破（纵向堆叠、不截断）
- [ ] 空态有出路
- [ ] Reduce Motion / Reduce Transparency 下可用
- [ ] 没有胶囊状态标签、没有自造光晕、没有渐变装饰

| # | 屏幕 | 状态 |
|---|---|---|
| 1 | 会话列表 | ✅ 已改造 |
| 2 | 通讯录 | ✅ 已是系统列表 |
| 3 | 我 | ✅ 已改造 |
| 4 | 聊天 | ✅ 开场 + 输入栏已改造 |
| 5–13 | 各二级页 | ✅ 已是 `List(.insetGrouped)` |

---

## 8. 反模式（明令禁止）

1. 自造画布 / 背景渐变 / 光源 / 颗粒
2. 手写色板（包括"暖色第二强调"）
3. 圆角方形头像、头像光晕
4. 空态的渐变圆形装饰
5. 行内胶囊标签
6. 用透明度伪造层级（应用系统 fill）
7. 自绘阴影做层次（应用系统背景色差）
8. 内容层用玻璃
9. 渐变文字、侧边彩条
10. 固定字号排正文

---

## 9. 与其它文档的关系

| 文档 | 回答的问题 |
|---|---|
| **本文档** | 本产品要什么 —— 在 Apple 约束内的自主决策 |
| [`APPLE-DESIGN-CONSTRAINTS.md`](APPLE-DESIGN-CONSTRAINTS.md) | Apple 允许什么、要求什么 —— 不可协商 |
| [`APPLE-HIG-DATA.md`](APPLE-HIG-DATA.md) | 从 developer.apple.com 抓取的官方数值（字号阶梯、材质规则） |

**冲突时以 `APPLE-DESIGN-CONSTRAINTS.md` 为准。**

---

## 变更记录

| 版本 | 轮次 | 改了什么 | 为什么 |
|---|---|---|---|
| v3「系统原生」 | 第 260 轮 | 全面改为系统语义色与系统组件；废弃暖夜画布、自造色板、光晕头像、胶囊标签、自造阴影 | 用户反馈「根本到不了 iOS 真实的美感」。根因不是调色，是整套设计语言是自造的，与系统控件并置必然不像 iOS |
| v2「暖夜」 | 第 220 轮 | 内容面改暖灰、新增暖色第二强调、恢复双光源画布 | 当时反馈「单调 / 无聊 / 没有使用欲望」 |
