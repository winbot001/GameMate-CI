# 雾光 Mist · Phase 2–4 实机截图

- **设备 / 视口**：iPhone 16 Pro 模拟器，402 × 874 pt（截图像素 1206 × 2622，@3x）
- **系统 / 编译器**：iOS 26.2 Simulator（`com.apple.CoreSimulator.SimRuntime.iOS-26-2`，设备 `70ADB6CE-EDF1-400D-9E44-7D1D48340749`），Xcode 16.4（16F6）
- **构建来源**：分支 `feat/mist-simplify-phase1` 的代码内容（对应修正后的验证提交（包含 `AppUsageTracker` 截图演示修复与截图校验器，与最终私有分支代码同树））；通过公开镜像 `winbot001/GameMate-CI` 临时脱敏验证分支 `verify/mist-phase2` 的 GitHub Actions run [`49796434667`](https://github.com/winbot001/GameMate-CI/actions/runs/49796434667) 模拟器 Debug 构建并用 `xcrun simctl io ... screenshot` 截取；不是 HTML 预览图。
- **同 run 验证**：模拟器 Debug 构建成功；全量单元测试 **1064 tests / 0 failures**（`** TEST SUCCEEDED **`）；22 张截图全部通过新的内容区渲染校验（1206×2622 尺寸 + 内容区亮度/非白覆盖/暗部覆盖/细节覆盖阈值，排除白屏+状态栏、纯色页与半渲染）。
- **复现脚本**：`Support/ci/capture-mist-phase2.sh <GameMate.app 路径> [模拟器 UDID] [check-mist-screenshot 校验器路径]`；校验器源码 `Support/ci/check-mist-screenshot.swift`，CI 用 `swiftc -O` 编译后传入。脚本对每张截图先轮询等待内容渲染通过校验，再隔 0.8s 复拍确认稳定，最后再校验全部 22 张；失败会打印具体原因并退出。
- **本次修正**：修复 `light-explore.png` 因启动/渲染竞态导致的空白白屏（改为内容渲染轮询 + 复拍稳定 + 内容区覆盖校验）；修复足迹演示中「放下手机」被启动时 `usage.markInteraction()` 覆盖为 0 的问题（`AppUsageTracker` 在 `-seedFootprintDemo` 下重置并锁定演示交互时间，最近一次交互在截图前 23 分钟，浅/深日/周截图均显示 **23 分钟**；叙事中相邻交互最大间隔 55 分钟保持不变）。

## 文件（浅色 light / 深色 dark 各 11 张）

| 文件 | 页面 / 状态 | 覆盖点 |
| --- | --- | --- |
| `light-today.png` / `dark-today.png` | 今天页：名句、黑胶组件、简报未读、主动提醒/自选异动、四页底栏 | 简报未读红点/数字（共享 `BriefingInboxStore`） |
| `light-today-read.png` / `dark-today-read.png` | 今天页：演示简报全部标为已读 | 简报已读联动（未读角标消失，显示「已读」） |
| `light-deck.png` / `dark-deck.png` | 全屏黑胶唱片页（含曲目进度、切歌、列表） | 保留音乐/黑胶 |
| `light-explore.png` / `dark-explore.png` | 探索页：标题 + 右上简报入口（有未读红点）、搜索、四分段 `全部 / 游戏·AI / 榜单·热搜 / GitHub`、资讯卡操作行 | 四分段、搜索、卡片动作 |
| `light-explore-read.png` / `dark-explore-read.png` | 探索页：演示简报已读 | 探索简报入口红点与今天页/收件箱联动归零 |
| `light-footprint.png` / `dark-footprint.png` | 足迹 › 状态（日）：「你这一天」叙事 + 今日数字/步数图 + 保存图片 + 四指标卡 + 活动时间轴开头 | 足迹只保留状态/待办/日记三段 |
| `light-footprint-week.png` / `dark-footprint-week.png` | 足迹 › 状态（周）：「这一周」周结算、日期范围、步数图、叙事、保存图片、指标卡 | 周结算与统计/叙事同一时间范围 |
| `light-whale.png` / `dark-whale.png` | 全屏鲸：顶栏会话历史 / 模型与执行位置合并胶囊（`deepseek-chat · 本地`）/ 新会话 / 资料库；输入栏 `+`、跨页迷你条 | 鲸顶栏、输入栏、迷你条（跨页） |
| `light-add-panel.png` / `dark-add-panel.png` | 鲸输入栏 `+` 面板 | 严格四项：相册、拍照、文件、深度研究 |
| `light-settings.png` / `dark-settings.png` | 设置页四组：AI 与偏好 / 内容与通知 / 数据与隐私 / 外观与关于 | 四组设置完整一屏可见 |
| `light-actions.png` / `dark-actions.png` | 设置 › 数据与隐私 › 助手动作：收据时间线与清空记录入口 | 助手动作迁入设置；撤销在 4 秒窗口内的收据上可用 |

## 截图演示数据边界

以下仅由 `ScreenshotMode` 启动参数触发，正常运行不带参数不会写入或展示演示内容：

- `-seedMistDemo`：写入两条今日演示简报（`AI 产品观察` / `独立游戏周刊`）并展示演示主动提醒与自选行情；若收件箱已有历史简报会一起展示，故截图为 3 条未读。`-briefingReadDemo` 会把全部演示简报标为已读（未读 0）。
- `-seedMusicDemo`：给 `AudioPlayerService` 设置演示曲目「暮色湖畔 3:48 / 当前 1:27」（不加载真实音频/不播放/不读真实文件）。
- `-seedDiscoverDemo`：探索页使用本地演示资讯/榜单/GitHub 数据（不依赖网络）；正常启动读取真实接口 + `FeedCache`。
- `-seedFootprintDemo`：写入本周演示 `LifeDay`（步数/专注/运动/打开次数）、演示活动快照（6,482 步、步数柱、38 分钟运动）、演示使用分布与交互时间（最近一次交互 23 分钟前，故「放下手机」为 23 分钟；启动期间的真实交互不会覆盖演示值）、演示待办与日记；正常启动读取 CoreMotion / 使用统计 / 真实待办日记。
- `-seedChatDemo`：鲸页使用内存对话样例，不读写真实会话。
- `-openSettings` / `-openActions` / `-openAddPanel` / `-footprintWeek`：仅用于打开对应界面/状态；助手动作页在空收据时写入 3 条不可撤销的演示收据用于展示（正常启动读取真实 `assistant_actions.json`）。
- 系统状态栏、灵动岛、安全区与日期时间为真实模拟器渲染。

截图使用启动参数：`-appearance light|dark` 与上面对应 `-seed*` / `-open*` 参数组合，详见 `Support/ci/capture-mist-phase2.sh`。
