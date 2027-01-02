> **历史快照说明（2026-12-08 补记）**
> 本文写于 2026-12-02，是当时「深海鲸 + 玻璃 Soft UI」落地过程的原始记录。
> 文件里引用的行号（如 `Theme.swift:64-174`、`:176-197`、`:235-243`）对应的是当时的版本，
> 现在 `Theme.swift` 只有 144 行、`GlassSoftUI.swift` 已增至 500+ 行，行号已不再准确。
> 另外，2026-12-08 的「深海鲸 2.0」重构已将画布卡面改为不透明表面、玻璃只保留在浮层，
> 本文的「39 个 .card() 调用点全部玻璃化」已不再是目标状态——只作设计来源与取舍记录保留。
> 新的规范请以 `design-system/gamemate/redesign-v2-preview.html` 与 `开发日志.md` 第 24 节为准。
# GameMate 玻璃 + Soft UI · 落地实施手册

> 配套文件：`gamemate-ui-all.html`（35 屏视觉基准）、`GlassSoftUI.swift`（可直接加入 Xcode 的参考实现）
> 适用工程：`GameMate.xcodeproj`，iOS 17.0 / Swift 5，UIKit + SwiftUI 混编
> 编写环境：Windows，**Swift 代码未在本机编译验证**，所有编译与真机校准需在 Mac + Xcode 15+ 完成

---

## 0. 先说结论

**不需要重写 35 个页面。** 这个工程已经把卡片、控件、背景收拢到少数几个集中式组件里，改 **6 个核心文件** 就能覆盖约 85% 的可见界面，剩下 16 个自绘卡片的 View 做收尾。

但「完全还原」有一个必须提前讲清的边界：**设计稿是 HTML/CSS，SwiftUI 无法 1:1 复刻 `backdrop-filter: blur(24px) saturate(180%)` 和 `inset box-shadow`**。iOS 的 `Material` 模糊半径与饱和度由系统固定、不可调，也没有原生内阴影。所以验收标准应该写成 **「视觉等效 + 各分辨率/深浅色/辅助功能下一致」**，而不是逐像素比对。第 5 节列了 5 个必然妥协点。

工作量（1 人、熟悉 SwiftUI、含真机调试的经验估计）：核心视觉 1~2 天，35 屏全部对齐 + 状态 + 验收约 4~6 天。

---

## 1. 现状盘点（精确到文件与行号）

| 位置 | 现状 | 设计稿要求 | 改动量 |
|---|---|---|---|
| `Core/Theme.swift:64-174` `Theme` | 纯色底 `#EDF2F6` / 纯黑，accent 约 `#3F7AE0` | 极光底 `#F4F8FF` / `#0C1220`，蓝青 `#3B82F6`→`#67C7FF` | 改色值 |
| `Core/Theme.swift:176-197` `AppBackground` | 2 个 `RadialGradient`（accent 12%） | 4 个指定色位的**椭圆**极光 | 整体替换 |
| `Core/Theme.swift:199-223` `CardStyle` | `RoundedRectangle(22).fill(card)` + 1px 描边 + 单层 shadow(radius 10, y 4) | 52% 白玻璃 + 24px 饱和模糊 + 三层投影 + 顶部内高光 | 整体替换 |
| `Core/Theme.swift:235-243` `.card()` / `.cardHigh()` | 扩展入口 | 保持不变（**签名不动，39 个调用点零改动**） | 0 |
| `Core/DesignSystem.swift:115-153` `SegmentedBar` | 纯色轨道 + 纯色选中块 | 内凹轨道 + 外凸选中块 | 小改 |
| `Core/Components.swift:177-214` `ChipBar` | `Capsule().fill(Theme.card)` | 玻璃 chip + 渐变选中 | 小改 |
| `Core/Components.swift:216-262` `GroupCard` / `GroupRow` | 纯色分组卡 | 玻璃分组 + `--hair` 分隔线 | 小改 |
| `Core/IconButtons.swift` 两个圆按钮 | `Circle().fill(Theme.cardHigh)` | Soft UI 外凸圆钮 | 小改 |
| `Core/GrowingTextView.swift` | 输入框 | 内凹 + 聚焦蓝环 + 错误红环 | 中改 |
| `Core/UndoBanner.swift` / `TodoFeedback.swift` | 深色实心胶囊 Toast | 玻璃胶囊 | 小改 |
| `App/RootView.swift:63-64` | `.toolbarBackground(.ultraThinMaterial, for: .tabBar)` 系统 tabBar | **悬浮圆角胶囊**（`margin 4/16/16`, `radius 34`） | 结构冲突，见 §3 Phase 5 |
| `App/RootView.swift:115-129` | `overrideUserInterfaceStyle` 统一改 window | 沿用即可 | 0 |
| `Views/` 下 16 个文件 | 直接手写 `RoundedRectangle(...).fill(Theme.card)` | 统一收拢到 `.glassCard()` | 逐个收尾 |
| 全工程 | `.sheet(` 16 处 | 玻璃 sheet | 中等 |
| 全工程 | **0 处** `accessibilityReduceTransparency` / `reduceMotion` | 必须补 | 见 §3 Phase 6 |

**顺手修**：`Theme.swift:69` 与 `:75` 的注释（`#2E7EA8`、`#2E9E7E`）与实际 `UIColor` 值（约 `#3F7AE0`、`#3F93D4`）对不上，是之前调色留下的旧注释。落地时以设计稿色板为准一并清理。

**版本约束**：Deployment Target = iOS 17.0 → 可以用 `.ultraThinMaterial` / `Material` / `strokeBorder` / `spring`；**不能用 iOS 26 的 `.glassEffect()`（Liquid Glass）**，那需要 Xcode 26 + `if #available(iOS 26, *)` 分支。不建议混用两套玻璃，观感会分裂。

---

## 2. CSS → SwiftUI 映射表

图例：✅ 直接对应 ⚠️ 视觉等效、需校准 ❌ 结构冲突、需改架构

| 设计稿 CSS | SwiftUI 实现 | 档 |
|---|---|---|
| `--glass: rgba(255,255,255,.52)` | `Color.white.opacity(scheme == .dark ? 0.07 : 0.52)`，用 `UIColor` 动态色 | ✅ |
| `backdrop-filter: blur(24px) saturate(180%)` | `shape.fill(.ultraThinMaterial)`；控件用 `.thinMaterial` | ⚠️ 半径与饱和度系统固定，不可调 |
| `blur(26px) saturate(190%)`（tabbar） | `.ultraThinMaterial` + 更高白填充 | ⚠️ |
| `border: 1px solid rgba(255,255,255,.78)` | `.strokeBorder(glassBorder, lineWidth: 1)` | ✅ |
| `box-shadow: 0 16px 38px rgba(84,116,170,.16)` | `.shadow(color: outerShadow, radius: 24, x: 0, y: 12)` | ✅ 数值按真机换算 |
| `inset 0 1px 0 rgba(255,255,255,.75)` | `.overlay { shape.strokeBorder(LinearGradient(白→透明), lineWidth: 1) }` | ✅ |
| `inset 3px 4px 10px ...`（内凹控件） | `InnerShadow`：粗描边 + 外投影 + `clipShape` 回内部 | ⚠️ 近似，需微调 |
| 4 个椭圆 `radial-gradient` | `CGContext` 预渲染 `UIImage`（`scaleBy` 压椭圆），见 `Aurora.image` | ⚠️ SwiftUI `RadialGradient` 只能画正圆 |
| `border-radius: 26/30/34` | `RoundedRectangle(cornerRadius:style:.continuous)` / `Capsule()` | ✅ |
| `font-weight: 250` + `tabular-nums` | `.system(weight:.thin, design:.rounded)` + `.monospacedDigit()` | ✅ |
| `Songti SC` 诗文 | `Font.custom("Songti SC", size:)` | ✅ 真机确认字体名 |
| `cubic-bezier(.22,1,.36,1)` / `320ms` | `.spring(response:0.32, dampingFraction:0.86)` | ⚠️ 手感近似 |
| 悬浮胶囊 tabbar | 系统 `TabView` 做不到，需隐藏系统 tabBar 自绘 | ❌ |
| sheet 的磨砂背景 | 系统 sheet 材质由系统控制，用 `.presentationBackground(...)` 干预 | ❌/⚠️ |
| 刘海 / 状态栏 | 系统提供，**不要画** | ✅ |
| 红涨绿跌 | `GainColor.up/down` 已有，换成设计稿 `#F0595A` / `#2AAE77` | ✅ |

---

## 3. 六阶段操作

### Phase 0 · 准备（半天）

1. 建分支 `feat/glass-soft-ui`，备份 `Theme.swift`、`DesignSystem.swift`、`Components.swift`。
2. 把 `design/GlassSoftUI.swift` 拖进 `GameMate` target（**新命名空间，零冲突**），先空跑编译。
3. 验收基准：打开 `gamemate-ui-all.html`，用「单屏聚焦」+ 方向键逐屏对照；建议导出 35 张 390×844 PNG 放进 `design/reference/` 便于真机并排。
4. 准备两台真机（iOS 17 与 iOS 18/26 各一），并打开「设置 → 辅助功能 → 显示与文字大小」里的**降低透明度、增强对比度、减弱动态效果**各跑一遍。
5. 装 Instruments 的 Core Animation 模板，Phase 6 要测滚动帧率。

### Phase 1 · 底色与色板（约 1 小时，一次覆盖 17 处背景）

改 `Core/Theme.swift`：

1. 把 `Theme` 里的 `bg` / `card` / `cardHigh` / `stroke` / `text*` / 语义色，**改成 `GlassSoft` 对应值**（或让 `Theme` 直接 `typealias` 转发到 `GlassSoft`，后续只维护一处）。
2. `AppBackground` 的 body 换成 `AuroraBackground()`：
   ```swift
   struct AppBackground: View {
       var body: some View { AuroraBackground() }
   }
   ```
   17 处 `AppBackground()` 调用全部自动生效。
3. **不要动** `applyWindowAppearance()` 与 `AppearanceMode`，动态色机制保持不变。
4. 验收：4 个 tab + 设置页底色一致；切深浅色无闪烁、无残留色块。若切换后极光没变，说明 `Environment(\.colorScheme)` 没跟上 window trait，改读 `UITraitCollection.current.userInterfaceStyle` 并在 `onChange(of: settings.appearance)` 里让 `Aurora.cache` 失效。

### Phase 2 · 卡片玻璃化（核心，一次覆盖 39 处 `.card()` + 7 处 `GroupCard`）

改 `Core/Theme.swift` 的 `CardStyle`，**签名保持不变**：

```swift
struct CardStyle: ViewModifier {
    var padding: CGFloat
    var fill: Color            // 保留参数，避免调用点改动
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content.glassCard(padding: padding, tint: tint)
    }
}
```

要点：
- 玻璃三层结构 = 材质底（带外投影）+ 52% 白填充 + 1px 白描边 + 顶部内高光，`GlassCard` 已封装。
- 深色：白填充降到 7%、描边 16%、外阴影换 `rgba(0,0,0,.42)` —— 都已在 `GlassSoft` 动态色里。
- `fill` 参数保留但不再使用；`tint` 继续用 `tint.opacity(0.08)` 叠色。
- `GroupCard` 换成 `.glassCard(padding: 0, corner: 26)`，注意它原本 `padding: 0`，别把内边距带进去。
- **性能红线**：`DashboardView` 是长 `ScrollView`，同屏 blur 层数控制在 8 层以内。列表里的重复行改用「半透明填充 + 无材质」，只给外层容器加一层材质。

### Phase 3 · 控件 Soft UI（半天）

| 文件 | 改法 |
|---|---|
| `DesignSystem.swift` `SegmentedBar` | 轨道 `.softInset(in: RoundedRectangle(15))`；选中块 `.softControl(in: RoundedRectangle(11))` |
| `Components.swift` `ChipBar` | 未选中 `Capsule().softCapsule()`；选中保留蓝青 `LinearGradient` + 蓝色外发光 |
| `Components.swift` `GroupRow` | 分隔线 `Rectangle().fill(GlassSoft.hair)` |
| `IconButtons.swift` 两个按钮 | `Circle().softControl(in: Circle())`；主按钮用 `LinearGradient(accent2→accent)` |
| `GrowingTextView.swift` | 输入框 `.insetCapsule()`；聚焦 / 错误态用 `.overlay { Capsule().strokeBorder(...) }` + 3pt 光环 |
| `SettingsView` 的 Toggle / 色板 | 轨道 `.softInset`，thumb 白色 + 小投影；色板圆角 10 → 12 |
| `UndoBanner.swift` / `TodoFeedback.swift` | `Capsule().glassCard(padding: 0, corner: 18)`，文字换 `GlassSoft.text` |

### Phase 4 · 自绘卡片收尾（16 个 View，约 1~2 天）

批量把 `RoundedRectangle(...).fill(Theme.card)` 换成 `.glassCard()`：

`AppDetailView` · `AssistantCards` · `AssistantView` · `CapabilitySheet` · `ChatBackgroundSheet` · `DashboardView` · `DiaryEditorView` · `DiaryPreviewView` · `DiscoverView` · `MusicLibraryView` · `NotesView` · `PlaceCardView` · `QuoteLibraryView` · `StockView` · `VoiceCallView` · `VolcanoCallView`

重点规则：
- **彩色大卡不要整卡套玻璃**：天气大卡、行情卡、六色资讯卡、Steam 折扣卡保持不透明渐变，只在卡内的标签 / 按钮用玻璃。半透明白叠在彩色渐变上会把白字对比度拉到 AA 以下。
- 聊天气泡： outgoing 保持实心蓝，incoming 用 `glassStrong`；别给每条消息套 `Material`。
- 语音光球：用 `Canvas` + `TimelineView` 或 `CADisplayLink` 画 21 根柱，**不要**用 21 个独立 View 各带动画。
- 诗文：`.gmSerif()`；大数字：`.gmHero()` + `.monospacedDigit()` + `.scaledHeroText()` 已有可复用。

### Phase 5 · 结构冲突件（决策点，约 1 天）

**TabBar（必须拍板）** —— 三选一：

| 方案 | 做法 | 代价 |
|---|---|---|
| A · 接受系统材质 | 保留 `TabView` + `.toolbarBackground(.ultraThinMaterial)`，只把玻璃卡片做足 | 最省；与设计稿差一个「悬浮胶囊」外形，**推荐** |
| B · 完全还原 | `.toolbar(.hidden, for: .tabBar)` + 自绘悬浮胶囊，自己管理 `router.tab` | 失去系统 badge、双击回顶、VoiceOver 语义；`TabBarReselectObserver` 已有可复用逻辑，但要重写手势 |
| C · 升 iOS 26 | 用系统 Liquid Glass | 需改 Deployment Target，丢掉 iOS 17~25 用户，且不能自定义饱和度 |

**sheet（16 处）**：系统 sheet 自带材质，再叠 `AppBackground()` 会出现嵌套模糊发灰。做法：sheet 根视图只放 `AuroraBackground()`（静态图，无材质），卡片才用 `Material`；或统一用 `.presentationBackground(GlassSoft.base)`。

**`ChatBackgroundView`**：用户已能选 7 套聊天背景 / 自定义图片。极光是「默认」档（`.system`），别覆盖用户的自定义图片分支；只把 `else` 分支的 `AppBackground()` 换成新的即可，色板档位保持不变。

### Phase 6 · 辅助功能、性能、验收（约 1 天）

1. **降低透明度**：`GlassCard` / `SoftControl` / `SoftInset` 已读 `@Environment(\.accessibilityReduceTransparency)`，开启后自动降级为不透明 `cardOpaque`。这是上架必需，设计稿没画这屏，建议补一屏进总览。
2. **增强对比度**：白玻璃上 `text2` 74% 可能不达标 → 对 `colorSchemeContrast == .increased` 时把 `text2/text3` 提到 100% / 75%，描边加深。
3. **减弱动态效果**：`UIAccessibility.isReduceMotionEnabled` 时把 `gmGlass` 换成 `.linear(duration:0.01)`，光球动画停帧。
4. **动态字体**：大标题 `.minimumScaleFactor` 已有；玻璃卡内文字开到「辅助功能超大字」时不裁切，需要 `.fixedSize(horizontal:false, vertical:true)` 与滚动。
5. **性能**：Instruments 跑 `DashboardView` / `DiscoverView` 长列表，目标 60fps；超了就减材质层数、给静态卡片 `drawingGroup()`。
6. **快照测试**（可选）：引入 `swift-snapshot-testing`，对 4 个主页 + 组件库各出 light/dark 两张，防回归。

---

## 4. 无法 100% 还原的 5 个点（写进验收标准）

1. **`blur` 半径与 `saturate` 系数不可调** —— `Material` 由系统决定，iOS 17 / 18 / 26 观感还不一样。只能在真机上选最接近的 `.ultraThinMaterial` / `.thinMaterial` 档位。
2. **`inset box-shadow` 只能近似** —— `InnerShadow` 是描边 + 投影 + 裁切的视觉技巧，边缘不如 CSS 柔和。
3. **悬浮胶囊 tabbar 与系统 `TabView` 冲突** —— 要 100% 还原就得自绘，代价见 Phase 5。
4. **系统 sheet / navigation bar 材质不可完全控制** —— 系统会在边缘加自己的模糊与渐变。
5. **极光是静态底图** —— 设计稿也是静态的，但如果后续要「随时间流动」，iOS 上没有 CSS 那种廉价的背景动画，需要 Metal / Core Animation 层。

> 建议：把验收标准定义为「**同一屏在浅/深、降低透明度开/关、iOS 17 与当前最新版上，层级关系、对比度、间距、圆角一致**」，材质细腻度允许合理偏差。

---

## 5. 逐屏验收清单（35 屏 / 7 组）

| 组 | 屏数 | 重点检查 |
|---|---|---|
| 主框架 | 5 | 4 个 tab 底色连续、tabbar 材质、启动页与授权引导的玻璃按钮 |
| 今天 | 7 | 天气大卡不套玻璃、行情红涨绿跌、诗文宋体、播放器玻璃、曲库列表无逐行模糊 |
| 鲸 | 9 | 气泡对比度、能力面板内凹输入、语音光球动画、两版通话页、聊天背景不冲突 |
| 发现 | 5 | 六色资讯卡文字可读、榜单徽章、App 详情、Steam 折扣、热搜徽标 |
| 足迹 | 4 | 待办 / 日记编辑器内凹输入框、空态、撤销 Toast |
| 设置 | 3 | 分组行分隔线、Toggle 轨道、色板、隐私页 |
| 全局 | 2 | 按钮四态、输入三态、骨架 / 空 / 错误 / 权限 / 确认卡 + **新增：降低透明度态** |

每屏对照方式：`gamemate-ui-all.html` 开「单屏聚焦」→ 真机同屏截图 → 并排看 ① 背景色位 ② 卡片圆角 ③ 描边亮度 ④ 文字对比度 ⑤ 控件凹凸方向 ⑥ 间距 4pt 栅格。

---

## 6. 优先级建议

如果时间有限，按这个顺序砍：

1. **P0（必做）**：Phase 1 + Phase 2 —— 底色 + 卡片玻璃化，一次改动观感变化最大。
2. **P1**：Phase 3 控件 + Phase 6 辅助功能降级（上架必需）。
3. **P2**：Phase 4 自绘卡片收尾。
4. **P3（可选）**：悬浮胶囊 tabbar、Liquid Glass 分支、快照测试。

---

## 7. 现在就能做的一步

```bash
# 在 Mac 上
git checkout -b feat/glass-soft-ui
# 把 design/GlassSoftUI.swift 拖进 Xcode 的 GameMate target，Cmd+B 编译
# 然后只改 Core/Theme.swift 两个地方：
#   1) AppBackground.body  ->  AuroraBackground()
#   2) CardStyle.body      ->  content.glassCard(padding: padding, tint: tint)
# Cmd+R 跑起来，先看「今天」和「设置」两页
```

**注意**：`GlassSoftUI.swift` 是新增文件、独立命名，加进 target 不会与现有代码冲突；但它替换 `CardStyle` / `AppBackground` 的改动会一次性影响 17 + 39 处调用，建议先在这两页目视确认再往下推。
