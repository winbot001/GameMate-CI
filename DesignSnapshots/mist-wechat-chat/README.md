# 雾光 · 鲸对话微信化与界面信息简化 · 模拟器截图

- **设备 / 视口**：iPhone 16 Pro 模拟器，402 × 874 pt（截图像素 1206 × 2622，@3x）；CI 用 `xcrun simctl create` 以设备类型 `com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro` + iOS 26.x 运行时创建。
- **构建来源**：私有分支 `feat/mist-wechat-chat-simplify` 代码提交 `8f33c30`（经公开镜像 `winbot001/GameMate-CI` 临时脱敏验证分支 `verify/mist-wechat-chat-b1d3295` 单提交 `270048b` 构建，临时替换 `.github/workflows/ios-ipa.yml` 跑全量 XCTest + 模拟器 Debug 构建 + 截图校验）。GitHub Actions run [`49978388060`](https://github.com/winbot001/GameMate-CI/actions/runs/49978388060)。
- **同 run 验证**：全量单元测试 **1081 tests / 0 failures**（`** TEST SUCCEEDED **`，含新增 `MistWeChatChatContractTests` 11 条）；10 张截图全部通过 `Support/ci/check-mist-screenshot.swift` 内容区渲染校验（1206×2622 + 亮度/非白/暗部/细节阈值；模拟器启动较慢的两张经轮询重试后通过）。
- **复现脚本**：`Support/ci/capture-mist-wechat-chat.sh <GameMate.app> [模拟器 UDID] [check-mist-screenshot]`。

## 文件（浅色 light / 深色 dark 各 5 张）

| 文件 | 内容 |
| --- | --- |
| `light-whale.png` / `dark-whale.png` | 鲸对话页：顶栏只留返回 · 居中「鲸」· 44pt 电话 ·「···」；零挂件微信式气泡（我=绿底右/鲸=白底或深蓝底左，34pt 圆角头像）；无过程卡 / 操作栏 / 元信息 / 来源小标签；底部只有输入栏（语音 / 发消息… / +），无底栏与迷你条 |
| `light-whale-menu.png` / `dark-whale-menu.png` | 点按 / 长按气泡后的深色横向小工具栏：只有「复制」「朗读」两项 + 指向气泡的小箭头（`-openBubbleMenu` 仅截图演示） |
| `light-today.png` / `dark-today.png` | 今天：名句 hero + 黑胶常驻卡；「简报收件箱」改为「N 条新简报」（按实际未读数）+ 红色角标 + 箭头，去掉被截断的主题小字；主动提醒 / 自选异动两列不变 |
| `light-explore.png` / `dark-explore.png` | 探索：卡片只留「分类 · 来源 / 标题 / 一行摘要」，去掉四联操作行（打开来源 / 总结 / 问鲸 / 存待办收进点开后的详情 sheet）；搜索、四分段、今日推荐 + 换一批、简报按钮保留 |
| `light-footprint.png` / `dark-footprint.png` | 足迹「你这一天」：保留标题 + 查看周结算 + 小图标保存图片、步数大数字、柱状图、时间轴刻度；去掉卡内重复日期行与长段旁白，换成一句真实数据短摘要；数字卡只留「运动时长」「放下手机」两张 |

## 截图演示数据边界

仅由启动参数触发，不影响正常启动：

- 鲸页：`-startTab whale -openAsk -seedChatDemo -seedMusicDemo`；气泡菜单另加 `-openBubbleMenu`（停在顶部并展开第一条鲸回复的两动作菜单）。
- 今天 / 探索 / 足迹：`-startTab home|discover|notes` + `-seedMistDemo -seedMusicDemo -seedDiscoverDemo -seedFootprintDemo`。
- 外观：`-appearance light|dark`；系统状态栏、灵动岛与安全区为模拟器真实渲染。

## 未覆盖 / 待真机验证

- 真实网络流式回复的逐字增长与原位滚动（本次仅以本地演示对话截图 + 单元测试契约覆盖）。
- 真机长按 / 点按气泡手势与朗读（讯飞 `x4_yezi` / 火山 / 系统回退）实际音频链路。
- 键盘弹出避让、动态字体大字号、减少动态 / 减少透明、横屏 / iPad 布局。
- 探索详情 sheet 四动作（总结 / 问鲸 / 存待办 / 打开来源）的交互跳转本次未单独截图。
