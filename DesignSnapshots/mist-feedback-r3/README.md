# 雾光真机反馈 r3 · 模拟器截图

- **设备 / 视口**：iPhone 16 Pro 模拟器，402 × 874 pt（截图像素 1206 × 2622，@3x）；CI 用 `xcrun simctl create` 以设备类型 `com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro` + iOS 18.6 运行时（22G86，Xcode 16.4 完整支持）创建。未使用 iOS 26 运行时：Xcode 16.4 下 `xcodebuild test` 会回落到 iOS 18.5（22F77），触发已知的 `libswiftWebKit.dylib` 启动崩溃。
- **构建来源**：私有分支 `winbot001/gamemate-mist-feedback-r3` 代码提交 `ca3923e`（经公开镜像 `winbot001/GameMate-CI` 临时脱敏验证分支 `verify/mist-feedback-r3-ca3923e` 单提交 `f20ffc5` 构建，临时替换 `.github/workflows/ios-ipa.yml` 跑全量 XCTest + 模拟器 Debug 构建 + 截图校验；临时分支与 run 已清理）。GitHub Actions run [`50211646073`](https://github.com/winbot001/GameMate-CI/actions/runs/50211646073)。
- **同 run 验证**：全量单元测试 **1107 tests / 0 failures**（`** TEST SUCCEEDED **`，含新增 `MistFeedbackR3Tests` 15 条）；8 张截图全部通过 `Support/ci/check-mist-screenshot.swift` 内容区渲染校验（1206×2622 + 亮度/非白/暗部/细节阈值），且截图流程通过 `ScreenshotMode.isScreenshotRun` 跳过真实传感器与权限弹窗。
- **复现脚本**：`Support/ci/capture-mist-feedback-r3.sh <GameMate.app> [模拟器 UDID] [check-mist-screenshot]`。

## 文件（浅色 light / 深色 dark 各 4 张）

| 文件 | 内容 |
| --- | --- |
| `light-today.png` / `dark-today.png` | 今天：新底栏顺序 **今天 / 鲸 / 足迹 / 探索**；名句区只留正文 + 来源；信息卡「自选异动」按顺序列出 4 只演示自选股（贵州茅台 +2.36% / 比亚迪 -1.00% / 宁德时代 +1.75% / 招商银行 +0.34%），名称 + 价格 + 涨跌幅一一对应、涨红跌绿 |
| `light-explore.png` / `dark-explore.png` | 探索：无搜索框；卡片与今日推荐正常；探索页（含详情 sheet）已无「问鲸」「存待办」，底部为新底栏顺序 |
| `light-footprint.png` / `dark-footprint.png` | 足迹「你这一天」：步数 + 柱状图 + 短摘要 + 运动时长 / 放下手机两张数字卡（截图使用 `-seedFootprintDemo` 演示数据）；底部为新底栏顺序 |
| `light-whale.png` / `dark-whale.png` | 鲸对话页：顶栏居中「鲸」+ 返回 / 电话 / ···，**顶部已无「已整理早期…对话摘要」条**；微信式气泡正常（截图使用 `-seedChatDemo` 演示对话） |

## 截图演示数据边界

- 鲸页：`-startTab whale -openAsk -seedChatDemo`；真实流式 / 定稿 / 换模型重答 / 断流继续的文字刷新由单测覆盖。
- 今天：`-startTab home -seedMistDemo -seedMusicDemo`；`-seedMistDemo` 且真实 `StockStore.codes` 为空时，自选异动读取 `MistDemoData.stockQuotes` 的 4 只演示行情，**不请求网络、不写入真实 StockStore**；正常路径仍读 `stock.codes` 全部自选 + `StockService.quotes(for:)`。
- 探索：`-startTab discover -seedDiscoverDemo -seedMistDemo -seedMusicDemo`。
- 足迹：`-startTab notes -seedFootprintDemo`。
- 外观：`-appearance light|dark`；系统状态栏、灵动岛与安全区为模拟器真实渲染。

## 本次截图未覆盖 / 待真机验证

- **自选股实时轮询**：今天页可见且 App 在前台时每 20 秒重新拉取 `StockService.quotes(for: stock.codes)`，进入页面 / 回到前台 / 自选变更立即刷新，切走 / 鲸全屏 / 退后台停止；单测覆盖映射、缺失/加载/错误降级与轮询策略，真实腾讯行情接口的 20 秒轮询刷新需在真机联网验证（含限频与长自选股列表）。
- 截图中的 4 只自选来自 `-seedMistDemo` 演示数据，真机按主人实际自选股（`stock.codes`）一一对应展示。
- 名句洗牌袋（同周期不重复、跨周期首尾不撞、同时间点稳定）由 `MistFeedbackR3Tests` 纯函数单测覆盖；截图只呈现当日当前一段。
- 鲸对话真实网络流式逐字增长与定稿文字刷新、足迹 CoreMotion 真实数据、真机「放下手机」计时仍需真机验证。