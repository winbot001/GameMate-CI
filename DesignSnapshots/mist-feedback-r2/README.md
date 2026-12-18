# 雾光反馈修复 r2 · 模拟器截图

- **设备 / 视口**：iPhone 16 Pro 模拟器，402 × 874 pt（截图像素 1206 × 2622，@3x）；CI 用 `xcrun simctl create` 以设备类型 `com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro` + iOS 26 运行时创建。
- **构建来源**：私有分支 `winbot001/gamemate-mist-feedback-r2` 代码提交 `46a8871`（经公开镜像 `winbot001/GameMate-CI` 临时脱敏验证分支 `verify/mist-feedback-r2-d7168b8` 单提交 `b01b50d` 构建，临时替换 `.github/workflows/ios-ipa.yml` 跑全量 XCTest + 模拟器 Debug 构建 + 截图校验）。GitHub Actions run [`50006152211`](https://github.com/winbot001/GameMate-CI/actions/runs/50006152211)。
- **同 run 验证**：全量单元测试 **1092 tests / 0 failures**（`** TEST SUCCEEDED **`，含新增 `MistFeedbackR2Tests` 11 条）；8 张截图全部通过 `Support/ci/check-mist-screenshot.swift` 内容区渲染校验（1206×2622 + 亮度/非白/暗部/细节阈值），且截图流程通过 `ScreenshotMode.isScreenshotRun` 跳过真实传感器与权限弹窗。
- **复现脚本**：`Support/ci/capture-mist-feedback-r2.sh <GameMate.app> [模拟器 UDID] [check-mist-screenshot]`。

## 文件（浅色 light / 深色 dark 各 4 张）

| 文件 | 内容 |
| --- | --- |
| `light-today.png` / `dark-today.png` | 今天：极简名句只留正文 + 来源，去掉「醍醐灌顶」「名句文库」「换一句」；下方黑胶卡与信息卡正常 |
| `light-explore.png` / `dark-explore.png` | 探索：去掉搜索框，保留四段切换 / 今日推荐 + 换一批 / 简报按钮 / 卡片 |
| `light-footprint.png` / `dark-footprint.png` | 足迹「你这一天」：步数 + 柱状图 + 短摘要 + 运动时长 / 放下手机两张数字卡（截图使用 `-seedFootprintDemo` 演示数据） |
| `light-whale.png` / `dark-whale.png` | 鲸对话页：顶栏居中「鲸」+ 鲸回复文字正常显示（截图使用 `-seedChatDemo` 演示对话） |

## 截图演示数据边界

- 鲸页：`-startTab whale -openAsk -seedChatDemo`；真实流式 / 定稿 / 换模型重答 / 断流继续的文字刷新由单测 `MistFeedbackR2Tests` 覆盖（`SelectableMessageText` 文本变化重排 + `ChatStreamRowBuilder` 行映射）。
- 今天：`-startTab home -seedMistDemo -seedMusicDemo`。
- 探索：`-startTab discover -seedDiscoverDemo -seedMistDemo -seedMusicDemo`。
- 足迹：`-startTab notes -seedFootprintDemo`。
- 外观：`-appearance light|dark`；系统状态栏、灵动岛与安全区为模拟器真实渲染。

## 未覆盖 / 待真机验证

- 鲸对话真实网络流式逐字增长与定稿文字刷新（本次以 `ChatStreamRowBuilder` 纯函数单测 + `SelectableMessageText` 缓存重排单测 + 演示对话截图覆盖）。
- 足迹 CoreMotion 真实数据：前台授权弹窗、CMPedometer 步数 / 逐小时步数 / 分段运动时长 / 授权后续启与回前台刷新（模拟器无传感器，截图仍使用演示数据；真实链路按代码路径 + 纯函数单测覆盖，需真机首次授权验证）。
- 真机「放下手机」随时间递增（进入页面后按 30 秒时钟刷新）。
