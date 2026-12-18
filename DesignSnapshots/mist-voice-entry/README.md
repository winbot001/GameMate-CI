# 雾光实时语音入口 + 设置页命中修复 · 实机截图

- **设备 / 视口**：iPhone 16 Pro 模拟器，402 × 874 pt（截图像素 1206 × 2622，@3x）；`macos-26-intel` runner 无预置 iPhone 16 Pro，CI 用 `xcrun simctl create` 以设备类型 `com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro` + 运行时 `com.apple.CoreSimulator.SimRuntime.iOS-26-2` 创建。
- **系统 / 编译器**：Xcode 26.6，iOS 26.2 Simulator。
- **构建来源**：私有分支 `fix/whale-voice-entry` 代码提交 `d7d820a`（经公开镜像 `winbot001/GameMate-CI` 临时脱敏验证分支 `verify/whale-voice-entry-intel26` 单提交构建，临时替换 `.github/workflows/ios-ipa.yml` 跑 Debug 单测 + 截图 + Release 归档）。GitHub Actions run [`49852623065`](https://github.com/winbot001/GameMate-CI/actions/runs/49852623065)。
- **同 run 验证**：全量单元测试 **1070 tests / 0 failures**（`** TEST SUCCEEDED **`，含新增 `VoiceEntryContractTests` 4 条、`SettingsHitTargetContractTests` 2 条）；4 张截图全部通过 `Support/ci/check-mist-screenshot.swift` 内容区渲染校验（1206×2622 + 亮度/非白/暗部/细节阈值）；Release archive 成功，未签名 IPA 校验通过（内嵌 Widgets / ShareExtension，无 `_CodeSignature` / `embedded.mobileprovision`，无 `NSSupportsLiveActivities`，保留 `gamemate` URL scheme）。
- **复现脚本**：`Support/ci/capture-whale-voice.sh <GameMate.app> <输出目录> [check-mist-screenshot] [模拟器 UDID]`。

## 文件（浅色 light / 深色 dark 各 2 张）

| 文件 | 内容 |
| --- | --- |
| `light-whale.png` / `dark-whale.png` | 鲸页顶栏：会话历史 / 模型与执行位置胶囊（`deepseek-chat · 本地` 完整显示，不再截断）/ 新会话 / 资料库 / 44×44pt 强调色电话入口（实时语音）；输入栏、跨页迷你条、底栏 |
| `light-settings.png` / `dark-settings.png` | 设置首页四组：导航行改为整行 `NavigationLink`、单一 chevron、每行 ≥ 44pt；普通按钮行（记忆与规则 / 简报与订阅 / 资料库 / 助手动作）同尺寸整行命中 |

## 截图演示数据边界

与 `DesignSnapshots/mist-phase2/README.md` 一致，仅由启动参数触发，不影响正常启动：

- 鲸页：`-startTab whale -openAsk -seedChatDemo -seedMusicDemo`（内存对话样例 + 演示曲目，不读写真实会话/音频）。
- 设置页：`-startTab home -openSettings -seedMistDemo -seedMusicDemo`（仅打开设置面板 + 演示曲目/简报数据）。
- 外观：`-appearance light|dark`；系统状态栏、灵动岛与安全区为模拟器真实渲染。
