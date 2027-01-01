# 雾光 Mist · Phase 1 实机截图

- **设备 / 视口**：iPhone 16 Pro 模拟器，402 × 874 pt（截图像素 1206 × 2622，@3x）
- **系统 / 编译器**：iOS 26.2 Simulator（`com.apple.CoreSimulator.SimRuntime.iOS-26-2`），Xcode 16.4（16F6），SDK 18.5
- **构建来源**：分支 `feat/mist-simplify-phase1` 的代码提交 `1d5266e`（同树内容）；通过公开镜像 `winbot001/GameMate-CI` 临时脱敏分支 `verify/mist-phase1` 的 GitHub Actions run [`49711726208`](https://github.com/winbot001/GameMate-CI/actions/runs/49711726208) 真机构建并用 `xcrun simctl io ... screenshot` 截取；不是 HTML 预览图。
- **同 run 验证**：模拟器 Debug 构建成功；全量单元测试 `1196 tests / 0 failures`（`** TEST SUCCEEDED **`）。
- **复现脚本**：`Support/ci/capture-mist-phase1.sh <GameMate.app 路径> [模拟器 UDID]`。

## 文件

| 文件 | 页面 / 状态 | 明暗 |
| --- | --- | --- |
| `light-today.png` / `dark-today.png` | 今天页：头部「今天」+ 系统日期、醍醐灌顶名句、常驻黑胶组件、简报/主动提醒/自选异动信息卡、四页底栏 | 浅 / 深 |
| `light-deck.png` / `dark-deck.png` | 全屏黑胶唱片页（按 Mist-16Pro 设计为沉浸深色，浅/深系统外观下均使用同一深色舞台） | 浅 / 深 |
| `light-mini-bar.png` / `dark-mini-bar.png` | 跨页迷你条：鲸页（全屏对话）底栏上方显示迷你条，与首页黑胶组件互斥 | 浅 / 深 |

## 截图演示数据边界

以下仅由 `ScreenshotMode` 启动参数触发，正常运行不带参数不会写入或展示演示内容：

- `-seedMistDemo`：写入两条今日演示简报（`AI 产品观察` / `独立游戏周刊`，未读 2）并展示演示主动提醒（设计方案评审）与演示自选行情（贵州茅台 +2.36%）；正常启动读取真实 `BriefingInboxStore` / `ProactiveMessages` / `StockStore` + `StockService`。
- `-seedMusicDemo`：给 `AudioPlayerService` 设置界面演示曲目「暮色湖畔 3:48 / 当前 1:27」（不加载真实音频、不播放声音、不读真实文件）；正常启动只展示真实曲库/导入音频/系统音乐资料库与真实空库状态。
- `-seedChatDemo`：鲸页使用内存对话样例，不读写真实会话。
- 系统状态栏、灵动岛与安全区为真实模拟器渲染；日期为运行当天系统日期。

截图使用启动参数：`-appearance light|dark -seedMistDemo -seedMusicDemo`（今天）、`-startTab home -openPlayer -seedMistDemo -seedMusicDemo`（黑胶）、`-startTab whale -openAsk -seedChatDemo -seedMusicDemo`（迷你条）。
