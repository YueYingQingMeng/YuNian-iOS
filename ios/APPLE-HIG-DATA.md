# 苹果官方 HIG 摘录（给设计/实现用的硬数据）

来源：developer.apple.com HIG 原文（Typography / Materials / Toolbars / Tab bars）
抓取日期：2026-12-03。**以下都是原文数据，不是我的推断。**

---

## 1. 字号阶梯（iOS，Large 默认档）— 逐字对应

| 文本样式 | 字重 | 字号 | 行高 | 强调字重 |
|---|---|---:|---:|---|
| Large Title | Regular | **34** | **41** | Bold |
| Title 1 | Regular | **28** | **34** | Bold |
| Title 2 | Regular | **22** | **28** | Bold |
| Title 3 | Regular | **20** | **25** | Semibold |
| Headline | **Semibold** | **17** | **22** | Semibold |
| Body | Regular | **17** | **22** | Semibold |
| Callout | Regular | **16** | **21** | Semibold |
| Subhead | Regular | **15** | **20** | Semibold |
| Footnote | Regular | **13** | **18** | Semibold |
| Caption 1 | Regular | **12** | **16** | Semibold |
| Caption 2 | Regular | **11** | **13** | Semibold |

**iOS 默认正文 17pt，最小 11pt。**

### Dynamic Type 的 Body 缩放表（必须照此实现）

| 档位 | 字号 / 行高 |
|---|---|
| xSmall | 14 / 19 |
| Small | 15 / 20 |
| Medium | 16 / 21 |
| **Large（默认）** | **17 / 22** |
| xLarge | 19 / 24 |
| xxLarge | 21 / 26 |
| xxxLarge | 23 / 29 |
| AX1 | 28 / 34 |
| AX2 | 33 / 40 |
| AX3 | 40 / 48 |
| AX4 | 47 / 56 |
| AX5 | 53 / 62 |

原文规则：
- 布局必须适配所有字号；用无障碍大字号测试。
- 随字号增大**缩放有意义的图标**（SF Symbols 自动做）。
- **尽量少截断**；大字号下要显示与标准字号同样多的有用内容。
- 大字号下改布局：行内元素拥挤时**改为纵向堆叠**。
- 大字号下**减少列数**。
- 无论字号多大都要**保持层级**，主要元素靠近顶部。
- 不是每个字都要放大：例如 tab 标题可以固定，内容放大。

### 字重规则（原文）
> "In general, avoid light font weights."
- 用 Regular / Medium / Semibold / Bold
- **避免 Ultralight / Thin / Light**，小字号尤其如此
- 用字重 + 字号 + 颜色**三者配合**建立层级
- **尽量减少字体种类**

### 其他
- 系统字体是可变字体，带**动态光学尺寸**；不要自己模拟光学尺寸。
- **不要内嵌系统字体**，用系统字体 API。
- 系统字体会在**每个字号自动调整字距（tracking）**——静态稿需要手动补。
- 宽栏长文用**松行距**；高度受限的列表行可用**紧行距**；但**三行以上不要用紧行距**。

---

## 2. 材质（Materials）— 原文规则

### 两层模型
- **Liquid Glass**：动态功能层，用于**控件与导航**（标签栏、侧边栏），浮在内容之上。
- **Standard materials**：用于**内容层**，做视觉区分。

### 原文禁令
> **"Don't use Liquid Glass in the content layer."**

唯一例外：内容层里的**瞬时交互控件**（slider、toggle）在激活态可用 Liquid Glass 外观。

> "Use Liquid Glass effects sparingly." 系统组件自动采用；自定义控件只用于最重要的功能元素。

### Liquid Glass 两个变体
| 变体 | 用途 | 原文 |
|---|---|---|
| `regular` | 背景可能影响可读性，或组件含大量文字（alert、sidebar、popover）。**多数系统组件用它** | 模糊并调整背景亮度 |
| `clear` | 浮在**媒体背景**（照片、视频）之上 | 高度半透明；亮背景需加**35% 不透明度的暗色遮罩** |

### iOS 内容层四种标准材质
| 材质 | 说明 |
|---|---|
| `ultraThin` | 大部分半透明 |
| `thin` | 偏半透明 |
| `regular` | 默认，略半透明 |
| `thick` | 偏不透明 |

### Vibrancy 层级（iOS）
- 标签：`label`（最高对比）→ `secondaryLabel` → `tertiaryLabel` → `quaternaryLabel`（最低）
  - 原文：除 quaternary 外，任何材质上都能用；**在 thin / ultraThin 上避免 quaternary**（对比太低）
- 填充：`fill` / `secondaryFill` / `tertiaryFill`
- 分隔线：单一 `separator` vibrancy，在所有材质上表现良好

### 选择原则（原文）
- 按**语义与推荐用途**选择，不按看起来的颜色；系统设置会改变外观。
- 材质上用**鲜艳颜色**保证可读性。
- 厚度权衡：越厚 → 文字与小细节对比越好；越薄 → 越能保留背景上下文。

---

## 3. 工具栏 / 导航栏 — 原文规则

- 三个位置：leading（返回、侧边栏开关、视图标题/文档菜单，**不可自定义**）、center、trailing（重要且常驻、inspector、搜索、More 菜单、**主操作**）。
- **工具栏分组最多 3 组。**
- **只有一个 `.prominent` 主操作，放在 trailing。**
- 文字按钮与符号按钮分开，多个文字按钮之间插入固定间距。
- 标题：**简洁，少于 15 个字符**；**不要用 App 名**。
- iOS 用**大标题**，滚动时过渡为标准标题，回顶部再变大。
- 用**标准返回/关闭符号**，不要写 "Back" / "Close" 文字。
- 优先**无边框系统符号**（不要自加描边圆圈）。

---

## 4. 标签栏（Tab bars）— 原文规则

- **浮在内容之上**，背景是 Liquid Glass，内容可透出。
- 紧凑视图：**图标在标签上方**；常规视图：图标与标签并排。
- 可包含一个**专用搜索 tab**（在最末）。
- 数量超限时，末尾变成 **More** tab。
- iPadOS 建议**默认 5 个或更少**。
- 角标是**红底白字的椭圆**，含数字或感叹号；**只用于关键信息**。

### 常用实测值（UIKit 默认，非 HIG 原文）
- iPhone `UITabBar` 高 **49pt**（不含安全区）；带 Home 指示器时总高 **83pt**（49 + 34 底部安全区）。

---

## 5. 落地到「予念」时必须遵守

1. 正文 17pt / 行高 22；次要文字 15/20；说明 13/18；极小 12/16。
2. 列表行最小高度 44pt；聊天列表行用 60–76pt 更接近信息（Messages）。
3. 内容层（气泡、卡片、设置行）**不用玻璃**；只有标签栏、导航栏可用系统材质。
4. 分隔线用 `separator` 语义色，左侧内缩 16pt（与文字对齐）。
5. 大标题 34pt Bold，滚动时折叠；标题 ≤15 字。
6. 主操作只有一个，放导航栏右侧。
7. 图标只用 SF Symbols，随字号缩放。
8. 大字号下改纵向堆叠、减少列数、保持层级。
9. 不用 Light/Thin 字重。
10. 暗色模式不是「把浅色变暗」，是独立校准的一套值。
