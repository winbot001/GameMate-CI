# 鲸（GameMate）

一个用 SwiftUI 写的 iOS 单机 App：AI 助手是主角，待办、天气、游戏新闻、大模型资讯、英伟达新闻、GitHub 热榜、手游免费/畅销榜、Steam 畅销榜、微博与知乎热搜、股市行情、本地音乐都是它可以调用、也能直出可视化卡片的能力模块。AI 助手支持 **DeepSeek** 与 **智谱 BigModel（GLM-4-Flash 免费模型）** 两家提供商，可随时切换；其余数据都来自公开免费接口，不需要注册任何东西。

## 界面结构（雾光 Mist · 四页）

从这一版起整体换成 **雾光（Mist）** 质感：浅色画布 `#CEE1EB` / 深色 `#102233`，强调色 `#065C87` / `#98D8FF`，玻璃面板与柔焦远山背景，明暗跟随系统。主框架是四页玻璃底栏：**今天 / 探索 / 足迹 / 鲸**；鲸以全屏独立页承载对话与资料库，底栏只在非鲸页常驻。

| 页面 | 内容 | 数据来源 |
| --- | --- | --- |
| 今天 | 雾光问候与日期、简报入口（共用未读状态）、A1 今日名句 / 黑胶音乐组件（点开全屏唱片页）、晴云/行情/待办等真实数据行 | 本地待办/日记/天气/行情汇总；DailyPassages 名句；AudioPlayerService |
| 探索 | 顶部标题 + 右上简报入口（与收件箱共用未读红点）；搜索框 + 分段 `全部 / 游戏·AI / 榜单·热搜 / GitHub`（榜单·热搜内含 App 畅销/免费、Steam、微博、知乎并带来源标签）；搜索只过滤当前分段；卡片可打开来源 / 总结 / 问鲸 / 存待办；GitHub 每日 Top 10 点开进入全屏鲸并自动分析（避免重复自动发送）；保留下拉刷新、换一批、离线缓存、无结果与重试 | 机核 / 游研社 RSS；量子位 RSS；GitHub Trending；iTunes RSS；Steam `featuredcategories`；微博热搜；知乎热榜 |
| 足迹 | 只有 `状态 / 待办 / 日记` 三段。状态首卡合并「你这一天」叙事 + 今日数字/步数图，可切「这一周」并保存图片；下方运动时长、放下手机、最长专注、应用使用，再往下是活动时间轴；待办保留周历与增删改完成/到期/重复/写日历；日记保留图片与新增/编辑/预览/删除；助手动作迁到设置 | CoreMotion（CMPedometer / CMMotionActivityManager）+ 本地 JSON + 系统 Speech / 日历 |
| 鲸 | 全屏单页：顶栏会话历史、模型与执行位置合并胶囊（与设置共用配置，离线显示实际引擎）、新会话、资料库、实时语音电话入口（44pt 热区，直达 `VoiceCallView`）；输入框「+」严格四项：相册 / 拍照 / 文件 / 深度研究；保留会话管理、Markdown 流式、工具过程与来源、引用追问、重答、朗读、导出、续跑、资料入库、附件、语音与深度任务报告 | DeepSeek / 智谱 BigModel OpenAI 兼容接口 + 本地工具调用；云端引擎可选；实时语音走火山引擎 |

设置分四组：**AI 与偏好**（模型与云端、记忆与规则、语音与朗读）、**内容与通知**（简报与订阅、提醒与自动化、小组件与 Siri）、**数据与隐私**（资料库、助手动作、定位与城市、分享与剪贴板、备份与隐私、离线缓存）、**外观与关于**（仅外观与关于）。

音乐没有单独页签：正在播放时底部有一条跨页常驻的迷你播放条（探索 / 足迹 / 鲸都在），点开是完整全屏黑胶唱片页。

## 雾光简化（Phase 1–4）

- **视觉**：`Core/MistTheme.swift` 统一语义色、动态字体、尺寸、面板/玻璃材质和缓存远山背景；全站移除了聊天背景、换肤、编辑锁、隐藏调试手势等旧装饰。
- **今天**：名句/黑胶组件 + 真实数据行；不再有早间仪式、今日一刻、答案卡或旧仪表盘。
- **探索**：四分段 + 来源标签 + 分享收件箱未读红点；搜索只过滤当前分段，失败有离线缓存与重试。
- **足迹**：三段式；「你这一天 / 这一周」共用同一时间范围，保存图片走 `ImageRenderer`；旧「我们 / 第一次收藏册 / 怪事册」已下线，三层记忆与规则合并进设置「记忆与规则」。
- **鲸**：全屏对话；「+」只保留相册 / 拍照 / 文件 / 深度研究；模型与执行位置合并为顶栏胶囊，与设置共用 `SettingsStore` / `CloudBridgeConfig`；顶栏保留 44×44pt 实时语音电话入口（`startCall()`，未配 Key 且无火山配置时跳设置），`open_screen("实时语音")` / `router.requestCall()` 统一由 `RootView` 单一 `fullScreenCover` 打开 `VoiceCallView`，任意页面（含鲸页）都可用。
- **旧功能收口**：今天一件事、答案卡、早间仪式、每日猜谜、实时活动/灵动岛、独立天气/股票详情页、旧 Dashboard/收藏/ProactiveBrief 均已删除；旧深链 `gamemate://ritual` 等安全回退到今天，旧 JSON 字段用 `decodeIfPresent` 兼容，升级不清空记录与 Keychain。

## 多端入口

- **小组件**：简化为主屏/锁屏的今日名句、待办数与未读简报等摘要，不再依赖「今天一件事」。
- **实时活动 / 灵动岛**：业务入口与 `NSSupportsLiveActivities` 键均已下线。
- **Siri / 快捷指令**：只保留 4 个——「问鲸」「记一句」「记日记」「记一条待办」；旧「今天什么安排」「完成今天那件事」已移除。

天气用 Open-Meteo，支持按城市名搜索（中文亦可），也可用当前坐标定位；入口在「今天」的数据行与助手工具/卡片里（独立天气详情页已下线）。

## 环境要求

- **macOS + Xcode 16 或更新版本**（工程使用 Xcode 16 的 file-system synchronized group 格式）
- iOS 17.0 及以上的 iPhone / iPad
- 不需要 CocoaPods / SPM 依赖，全部是系统框架

> iOS App 只能在这台 Mac 上编译和签名，Windows 上无法构建。这个目录里已经是完整可直接打开的工程。

## 在你自己的 Mac 上跑起来（约 5 分钟）

1. 把整个 `GameMate` 文件夹拷到 Mac 上。
2. 双击 `GameMate.xcodeproj` 打开。
3. 左侧选中 **GameMate** target → **Signing & Capabilities**：
   - 勾选 **Automatically manage signing**
   - **Team** 选择你的 Apple ID（没有就点 Add Account 用免费账号登录）
   - 如果提示 Bundle Identifier 已被占用，把 `com.example.gamemate` 改成 `com.你的名字.gamemate`
4. 顶部设备选一台模拟器（如 iPhone 16）或插上 iPhone，按 **⌘R**。
5. 首次真机运行后，在 iPhone 的「设置 › 通用 › VPN 与设备管理」里信任你的开发者证书。

免费 Apple ID 签名的 App 7 天后需要重新运行一次；付费开发者账号（$99/年）没有这个限制。

### 如果 Xcode 打不开工程

用到的工程格式需要 Xcode 16+。如果你的 Xcode 是 15 或更早：

```bash
brew install xcodegen
cd GameMate
xcodegen generate
open GameMate.xcodeproj
```

仓库里已经带了等价的 `project.yml`。

## 没有 Mac：Codemagic 出 IPA

GitHub Actions 的 macOS 分钟数用完后会卡在「账户有未付款项」——注意这卡的是 **Actions 的构建额度**，不是仓库本身。所以最省事的路线是：**代码继续留在 GitHub，只把编译这一步换给 Codemagic 的 Mac 机器**，一行 git 都不用敲。

`codemagic.yaml` 已经写好，分两个工作流：

| 工作流 | 干什么 | 触发 |
| --- | --- | --- |
| `ios-ipa` | 跑单元测试 → 编真机 Release 包 → 打成 `GameMate.ipa`（不签名） | **仅手动**（不再监听 main push） |
| `preview` | 编模拟器包 → 逐页截图（三个画布 + 对话页 + 探索各来源 + 播放器 + 日记/助手动作） | 手动 |

> **自动构建只有一套**：GitHub Actions 的 `ios-ipa.yml` 监听 `main` push；Codemagic 的
> `ios-ipa` 只保留手动运行，避免两套 CI 同时跑单测和打包。需要把代码同步到公开镜像
> `winbot001/GameMate-CI` 时，按 [`Support/ci/mirror-sync.md`](Support/ci/mirror-sync.md)
> 用 `git commit-tree` 生成一个脱敏单提交再 push。

不签名是故意的：装到真机上由 Sideloadly 用你自己的 Apple ID 重签。

### 路线 A（推荐）：直接用现有的 GitHub 仓库

1. 打开 https://codemagic.io，用 **GitHub** 账号登录并授权（只要求读仓库 + 注册 webhook 的权限）。
2. **Add application** → 选 GitHub → 选中 `winbot001/GameMate` → 框架选 **Flutter/Other → iOS**。
3. Codemagic 会自动读取仓库根目录的 `codemagic.yaml`，工作流列表里出现 `ios-ipa` 和 `preview`。
4. 点 `ios-ipa` 的 **Start new build**，约 5 分钟出包，在构建页面的 **Artifacts** 里下载 `GameMate.ipa`。

### 路线 B：代码搬到 Bitbucket 私有仓库

GitLab.com 目前对部分地区限制注册，官方引导的极狐页面又是 404，那就换 Bitbucket——Codemagic 同样原生支持。

1. 打开 https://bitbucket.org 注册，新建 **Repository**，勾掉「Private repository」（即保持 **Private**），**不要**勾「Include a README?」。
2. 生成 App password：右上角头像 › **Personal settings** › **App passwords** › **Create app password**，权限至少勾 `Repositories: Read`、`Repositories: Write`。
3. 把本地代码推上去（用户名填 Bitbucket 用户名，密码填刚才那个 app password）：

```powershell
cd D:\ai_work\claude\GameMate
```
```powershell
git remote add bitbucket "https://bitbucket.org/你的用户名/你的仓库名.git"
```
```powershell
git push -u bitbucket main
```

4. Codemagic 登录时改用 **Bitbucket** 账号授权，后面和路线 A 第 2–4 步一样。

> 仓库名建议用全小写（Bitbucket 对大小写不敏感，`GameMate` 和 `gamemate` 可能撞车）。
>
> 如果不想让代码同时留在 GitHub，把它改成 private 或删掉即可；这一步我没有动，需要你自己操作。

免费额度大约是**每月 500 分钟**（macOS M2 机器，具体以 Codemagic 官网当时的价格页为准），一次完整构建约 5 分钟、截图工作流约 7 分钟，够用几十次。

### 补充：想顺带跑 AI 助手端到端测试

`ios-ipa` 里没有接 DeepSeek/智谱，因为 Key 不该跟着仓库走。如果要在 Codemagic 上验证助手，在 Codemagic **Environment variables** 里加一组名为 `secrets` 的变量（`DEEPSEEK_KEY`、`ZHIPU_KEY`、`TAVILY_KEY`，勾上 secure），再在 `codemagic.yaml` 的 `ios-ipa` 工作流里加 `groups: [secrets]` 和一个 `simctl launch -askAssistant` 的步骤——日常出包不需要，跳过即可。

### 自动构建：GitHub Actions 出未签名 IPA

仓库里的 `.github/workflows/ios-ipa.yml` 是**唯一自动构建**：跑单测 → Release archive → 未签名 `GameMate.ipa`，artifact 保留 14 天。触发方式：push 到 `main`，或在 Actions 页面手动 **Run workflow**（可勾 `skip_tests` 只出包）。运行 `gh workflow run ios-ipa.yml --ref main` 也可以手动触发。

## 常见改动位置

| 想改什么 | 改哪里 |
| --- | --- |
| App 显示名、Bundle ID | `GameMate.xcodeproj` 的 target 设置，或 `project.yml` |
| 默认城市 | 首次启动不设默认城市，用户在设置里搜索选择；逻辑在 `SettingsStore` |
| 游戏新闻源的 RSS | `GameMate/Services/NewsService.swift` 的 `gameFeeds` |
| 国内新闻源 / 国内热榜 | `GameMate/Services/NewsService.swift` 的 `fetchDomesticNews`、`GameMate/Services/HotSearchService.swift` 的 `fetch(_:)` |
| 大模型资讯关键词 | `SettingsStore.aiKeywords` 默认值（当前没有设置页入口） |
| App Store / Steam 榜单区域 | `SettingsStore.appStoreRegion` / `steamRegion` 默认值（当前没有设置页入口） |
| 配色 / 卡面 | `GameMate/Core/GlassSoftUI.swift`（唯一色板）与 `GameMate/Core/Theme.swift`（角色别名） |
| 10 类卡片的字段 | `GameMate/Models/ChatCard.swift` |
| 卡片长什么样、能点什么 | `GameMate/Views/AssistantCards.swift` |
| 写操作边界（直执 / 强确认） | `GameMate/Services/AssistantTool.swift` 的 `ToolAccess` 与各工具的 `dynamicAccess` |
| 助手的跨页上下文 | `GameMate/Services/AskContext.swift` + `AssistantContext.swift` |
| 活动监控 / 步数与运动 | `GameMate/Services/ActivityMonitorService.swift`、`AppUsageTracker.swift` |
| 全站字号规范 | `GameMate/Core/Theme.swift` 的 `GMType`（唯一字号来源）与 `DesignSystem.swift` |
| 三层记忆 / 提炼 | `GameMate/Services/AssistantMemory.swift`、`MemoryExtractor.swift` |
| 模型提供商 / Base URL / 模型与 Key 槽位 | `GameMate/Services/AIProvider.swift`、`DeepSeekService.swift`、`SettingsView` 的「助手」分组（`AIProviderTests.swift` 覆盖） |
| 称呼（唯一注入提示词的人设项） | `SettingsStore.assistantName` + `SettingsView` 的「助手 › 称呼」 |
| 实时波形 | `GameMate/Views/LiveAudioWaveformView.swift` |
| 待办存储位置 | `GameMate/Services/TodoStore.swift` |

## AI 助手怎么用

1. 二选一准备一个模型 Key：
   - **DeepSeek**：去 platform.deepseek.com 注册并创建 API Key（按量付费）；
   - **智谱 BigModel（免费）**：去 bigmodel.cn 注册，在控制台创建 API Key，内置免费模型 `glm-4-flash` 直接可用。
2. 想让它能通用联网搜索（`web_search`），再去 tavily.com 建一个 Key（每月 1000 次免费）。**这份 Key 只给 `web_search` 用**：国内综合新闻与国内热榜走公开免 Key 接口（新浪、网易、澎湃、36氪、IT之家、中国新闻网、百度、今日头条、腾讯新闻等），不填 Tavily Key 也能查；DeepSeek / 智谱 API 本身不自带联网，联网能力来自 App 注册的这些工具
3. App 内「设置 › AI 与偏好 › 模型与云端」，顶部先选 **DeepSeek / 智谱 BigModel（免费）**，再粘贴对应的 Key → 保存 → 点「测试连接」确认可用（会显示真实延迟）；两家的 Key 存在各自独立的 Keychain 槽位，切换不会互相覆盖
4. 智谱可在「模型」里选预设（`glm-4-flash` / `glm-4-flash-250414` / `glm-4.5-flash` / `glm-4-air`），也可以直接填自定义模型 ID，适配智谱后续新上的免费模型
5. 任意页面点底部三段 Dock 上方的 AI 输入条，展开建议后点「键盘输入」直接打字；点输入框左边的波形钮说话，长按进实时语音

助手可调用的工具（共 27 个；下表是 23 个基础工具，另有 4 个补充工具见表格下方）。由 30→27 确认删除：`get_stock_quote` 并入 `get_stock`，`manage_diary` 并入 `write_diary` / `read_diary`，`get_footprint_summary` 并入 `get_activity_status`（新增近 N 天参数）：

| 工具 | 能干什么 | 读写 |
| --- | --- | --- |
| `web_search` | 通用联网搜索（Tavily，需要在设置里单独填 Key）。价格、产品发布、赛程这类问题走这里；国内新闻 / 热榜不需要它 | 读 |
| `fetch_url` | 读网页正文，搜索摘要不够细时用 | 读 |
| `get_weather` | 任意城市或默认城市的天气、体感、空气质量和三天预报 | 读 |
| `get_my_location` | 当前位置地址（需要定位权限），会出一张可导航的地点卡 | 读 |
| `search_nearby` | 按当前位置找附近的店/地点，返回名称、距离和地图 | 读 |
| `get_news` | 游戏 / 大模型 / 英伟达 / 国内综合新闻（`kind: "china"`，覆盖新浪、网易、澎湃、36氪、IT之家、中国新闻网，公开免 Key，可带 `query` 按关键词筛选），前三条直出资讯卡 | 读 |
| `get_rankings` | GitHub、手游免费榜、畅销榜、Steam、微博、知乎、百度热搜、今日头条热榜、腾讯新闻热榜、澎湃热榜，直出榜单卡 | 读 |
| `get_stock` | 大盘、个股、自选、板块行情 | 读 |
| `read_diary` | 读最近几天的日记 | 读 |
| `plan_day` | 把一天排成日程提案卡（只生成提案，用户在卡上点「全部写入」才落库） | 读 |
| `get_activity_status` | 今日步数、运动/骑行时长、放下手机与最长专注、使用分布；`days > 0` 时返回近 N 天每日记录与汇总（原足迹摘要能力，全部本机自动采集） | 读 |
| `control_music` | 暂停/继续/上一首/下一首/停止 | 读 |
| `open_screen` | 打开今天/探索/足迹/股票/实时语音/对话页 | 读 |
| `remember` | 记住用户偏好（「鲸记得什么」→「记忆」可查看与删除） | 新增 |
| `manage_todos` | 查看待办、新增待办 | 新增 |
| `update_todo` | 完成 / 改期 / 删除待办 | 改·删 |
| `write_diary` | 把一段话写进今天日记 | 新增 |
| `manage_position` | 记录或清除持仓成本 | 改·删 |
| `set_alarm` | 一次性闹钟 / 提醒 | 新增 |
| `manage_alarms` | 查看或取消闹钟 | 读·删 |
| `schedule_task` | 每天/每周固定时间执行一段指令 | 新增 |
| `manage_scheduled_tasks` | 查看或删除定时任务 | 读·删 |
| `undo_last_action` | 撤销刚执行的一次写操作 | 写 |

补充工具（4 个，注册在 `WhaleToolRegistry`，与上面的基础工具一起发给模型）：

| 工具 | 能干什么 | 读写 |
| --- | --- | --- |
| `github_repo_brief` | 查仓库实据：全名、地址、简介、主要语言、星数、标签、最近推送和 README 开头；查到的仓库登记为可点来源 | 读 |
| `get_discover_feed` | 查今日内容与热榜：GitHub 每日涨星、游戏 / 大模型资讯、国内综合新闻（新浪、网易、澎湃、36氪、IT之家、中国新闻网）、Steam、微博 / 知乎 / 百度 / 今日头条 / 腾讯新闻 / 澎湃热榜、App Store 榜单 | 读 |
| `save_user_rule` | 保存一条用户明确立下的长期输出规矩，进「我的规则」，可随时关掉 | 新增 |
| `search_knowledge_base` | 检索本机资料库，返回片段、标题、日期、页码和出处；默认 5 条，最多 20 条 | 读 |

### 写操作规则（S2）

- **新增类**（加待办、写日记、设闹钟、建定时任务、记记忆、记持仓、排日程）：**直接执行**，执行后立刻落一条收据，底部给 4 秒「撤销」条。
- **删除 / 清空 / 移出类**：**删除确认**，执行后同样留收据。
- 所有收据都写进 `Application Support/assistant_actions.json`，在「设置 › 数据与隐私 › 助手动作」可以长期回看与撤销。

Key 存在 iOS Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），DeepSeek 用 `deepseek.apiKey`、智谱用 `zhipu.apiKey` 两个独立槽位，不写进代码、不进 git、不同步 iCloud。普通语音输入用系统 Speech 框架转写成文字（设备支持时优先本机识别）；配好火山凭证后实时语音走火山端到端（音频会发到火山），未配置时退回系统识别 + DeepSeek + 朗读；朗读默认系统 TTS，配了讯飞 Key 则走讯飞在线合成。火山与讯飞的凭据同样只存本机 Keychain。

对话按会话存到 `Application Support/conversations/` 下（每段保留最近 100 条），重启 App 还在；老版本的单文件 `assistant_chat.json` 会自动迁移成第一段对话。助手说「记住…」时写进 `assistant_memory_v3.json`，下次请求自动拼进 system prompt；「鲸记得什么 → 记忆」能看到、能删除。注意只恢复对话文字，不恢复当时的工具结果——旧数据放久了会过时。

模型不再写死：`AIProvider` 统一管理提供商、Base URL、当前模型与 Keychain 槽位。DeepSeek 默认 `deepseek-chat`（`deepseek-reasoner` / `deepseek-flash` 也可选），Base 为 `https://api.deepseek.com`；智谱默认免费档 `glm-4-flash`，Base 为 `https://open.bigmodel.cn/api/paas/v4`，可自定义模型 ID。`AIRequestBuilder` 会按提供商清理请求体（空的 `tool_calls`、别家私有字段等），`AISSEAccumulator` 容错解析 SSE（空 `content`、缺失 `index`、只有 `usage` 的尾块）。可用性已用真实 key 验证过：工具调用往返、`content: null` 的 assistant 消息、`tool` 结果回传都能正常拿到回答。老用户升级后默认仍是 DeepSeek，原 Key 与配置完全不用动。

### 三层记忆：鲸眼里的你（记忆中心 ›「记忆」）

- **长期偏好**（`longTerm`）：常驻城市、称呼、稳定喜好，一直带入对话；
- **近期惦记**（`recentFocus`）：最近在忙/在担心的事，默认 7 天自然淡出，可置顶或一键升级为长期偏好；
- **行为规律**（`patterns`）：鲸归纳的习惯。探索页已经没有「少看这类」入口；早期写入的 `dislike:` 事实只作为历史数据保留并默认隐藏，不再参与推荐或提示词。

存储升级为 `Application Support/assistant_memory_v3.json`，旧版 `assistant_memory_v2.json` / `assistant_memory.json` 会自动迁移为「长期偏好」，不会丢数据。入口：设置 › AI 与偏好 › 记忆与规则（三层记忆 + 我的规则合并）。长对话或写完日记后，鲸会在后台静默提炼 1 条新变化（30 分钟节流），并留一条可撤销收据。

### 本地资料库（Phase 3 RAG）

一个只存在本机的资料库：把收进来的 PDF、文本、回答和简报切成片段，对话里按需检索。

- **入口**：设置 › 数据与隐私 › 资料库（`KnowledgeBaseView`）；鲸顶栏资料库按钮；`gamemate://knowledge?id=<文档 id>` 深链直接打开某份文档。分享扩展里另有「存进资料库」。
- **收录来源**：
  - 资料库页右上「导入」：PDF、纯文本、Markdown、JSON、CSV（`KnowledgeBaseView` 的 `.fileImporter`）。文本按 UTF-8 / UTF-16 容错读取（最后回退 Latin-1），PDF 用 PDFKit 逐页取字；扫描件对前 3 页走 Vision OCR，其余页在文末注明只识别了前 N 页（`AttachmentProcessor.scannedPDFPageLimit`）。
  - 对话回答「收进资料库」、附件预览里的 PDF / 文本 / 有正文的文件 / 已 OCR 的图片、简报详情、深度任务报告「收进资料库」。
  - 分享扩展的「存进资料库」：只存分享过来的文字和链接，**不联网抓正文**；纯图片没有可索引文字，不显示这个按钮（`KnowledgeLibrary.importSharePayload`）。
  - 同一 `sourceURL` 或相同内容指纹（FNV-1a）只存一份，重复入库返回「已经有」（`KnowledgeBaseStore.insertLocked`）。
- **存储与检索**：系统 `import SQLite3`，落盘 `Application Support/knowledge_base.sqlite`（WAL）；`documents` / `chunks` / `chunks_fts` 三张表。FTS5 建表失败时自动降级 `LIKE` 检索，入库流程不受影响。切片目标 400 字、相邻重叠 60 字；单个自然段超过目标长度就按句拆，单句超长按字数硬拆，原文不丢；切片不跨页，保证页码指得准（`KnowledgeChunker`）。
- **进对话**：工具 `search_knowledge_base`（默认 5 条，最多 20 条）经 `MemoryHub.searchKnowledge` 检索；命中片段、标题、日期和页码回给模型，同时把每条出处登记为可点来源，链接是 `gamemate://knowledge?id=<文档 id>`，点开回到那份文档的切片预览。资料库片段不进入常驻 system prompt，只在调用工具时检索。
- **备份**：v4 备份先 `PRAGMA wal_checkpoint(TRUNCATE)` 把 WAL 落回主库，再读 `knowledge_base.sqlite` 快照并以 base64 写进备份 JSON；恢复前校验 SQLite 文件头和字节数（`BackupBuilder` / `KnowledgeBaseStore.replaceDatabase`）。
- **不上传**：库文件、切片和索引只落在 `Application Support`，入库过程不联网。唯一的例外是对话里调用 `search_knowledge_base`：命中的片段会作为工具结果进入那一次模型请求，和别的工具结果走同一条路；分享扩展的「存进资料库」本身不经过模型。
- **已知限制**：
  - 扫描版 PDF 只 OCR 前 3 页（`AttachmentProcessor.scannedPDFPageLimit = 3`），后面的页不识别，只在文末注明。
  - 分词只覆盖中文（单字、相邻双字和隔一字双字）和英文 / 数字（`KnowledgeTokenizer`）；其它文字没有词元，检索主要靠 LIKE 整段兜底，词级召回弱。
  - 分享扩展里的网页只存链接和分享文字，不抓正文。
  - 资料库页的「导入」声明接受 PDF、纯文本、Markdown、JSON、CSV；图片不在选择范围。

### 深度任务（Phase 3.5）

把一个需要多步调研的大问题拆成可编辑计划，按依赖并发查实据，跑完自检并生成一份离线报告。

- **怎么发起**：全屏鲸输入框「+」→ 深度研究；当前输入会作为目标带进全屏 `DeepTaskFlowView`。已有任务会从顶栏进度条 / 面板继续（状态恢复与断点续跑沿用原有 `DeepTaskCenter` / `DeepTaskStore`）。它没有注册成模型工具，也没接 Siri / 快捷指令；普通聊天不会经过它。
- **四阶段**：
  1. **拆解**：`makePlan()` 让模型给一份 JSON 计划，解析失败退回确定性兜底；停在 `awaitingApproval`，可以删步骤、追加一步或改目标。
  2. **执行**：按 `dependsOn` 分波次，按 `maxConcurrency` 并发；每步只把自己的检索词交给工具，完整对话历史和别的步骤的原始网页不进入这一步。
  3. **重规划 / 质检**：`DeepTaskStepGate` 要求非汇总步骤至少有 2 条可用实据；不过关就按 attempts 改写检索词重试，重试耗尽标成 `degraded` 并写清缺口。运行中插话会写入 `userGuidance`，在下一波次前触发一次轻量重规划，已完成步骤的成果不动（`injectGuidance` / `performReplan`）。
  4. **自验与报告**：所有步骤进入终态后生成报告 → `DeepTaskReportLimits` 裁剪 → `DeepTaskVerifier` 做硬校验（HTML 结构、图表数值、步骤覆盖、来源直链、零外部资源），最多再做一轮确定性修补。
- **断点续跑**：步骤状态变化都落盘到 `Application Support/agent_tasks/<taskId>.json`，索引是 `index.json`，最多保留最近 30 条；App 重启后把 `running` / `retrying` 收回 `pending`，`resume()` 跳过已完成步骤继续（`DeepTaskStore`）。
- **预算**：默认最多 12 步（上限 24）、每步重试 2 次、并发 3（上限 4）、单步 25 秒（5–90 秒）、整轮 300 秒（30–1800 秒）。单步的超时是所有重试共享的一份 deadline，`DeepTaskLiveTools` 只拿剩余时间调底层工具；整轮超时后剩余步骤如实标成跳过（`DeepTaskBudget`）。
- **暂停 / 取消**：暂停会在当前一波跑完后停，已完成结果保留；取消会让在飞步骤立刻放弃（`group.cancelAll()`，工具侧 deadline 兜底），并按降级如实记录。
- **报告**：HTML 是单文件，零 CDN、零外部样式和脚本，图表是内联 SVG；PDF 导出优先 `WKWebView.createPDF`，失败回退 `UIGraphicsPDFRenderer` 的 A4 分页。降级步骤和「没有可点击来源」会补进 `dataGaps`，来源只保留真实 http(s) 直链。
- **体量上限**：板块 30 个、每节要点 12 条、单条 200 字、来源 40 个、HTML 4 MB（按 UTF-8 字节计）；超限就裁剪，并在 `dataGaps` 注明「已裁剪」（`DeepTaskReportLimits`）。
- **本机与云端**：任务记录和报告都写在 `Application Support/agent_tasks/`，本地引擎不依赖云端。只有另配对了「云端引擎」并主动选择云端时，才会走腾讯云 Hermes（`CloudDeepTaskCenter`）；云端失败可一键回退本地执行。

### 助手设置与表达

「设置 › AI 与偏好」现在是模型与云端（提供商 / Key / **称呼** / 联网搜索 Key / 云端引擎）、**记忆与规则**（三层记忆 + 用户明确立下的长期输出规矩，可置顶 / 升级 / 启停 / 删除）和语音与朗读。真正注入人设的只有「称呼」；原来的「鲸的性格」分组与**回答长度**、**聊天温度**两个滑块已删除，语气 / 性格不再注入提示词。系统提示只保留身份、工具规则与本地上下文，输出要求里写明「不写客套话和免责套话」——没有单独的「去 AI 腔」宪法，也不再规定固定句数。

### 手机活动与使用足迹（100% 零配置）

- 足迹 › 状态只做三块**原生、自动**的数据，不需要任何外部 App 或快捷指令配置：
  1. **运动与步数**：CoreMotion 在本机读今日步数/距离、当前运动状态、步行/跑步/骑行/静止时长；
  2. **放下手机 / 专注间隔**：用本机交互时间戳推算「已放下手机」和「今日最长专注」；
  3. **今日活动时间轴 + 使用分布**：四色时间轴（步行 / 运动 / 看手机 / 放下静置）+ GameMate 内今天/探索/鲸对话/足迹/自选/音乐各板块的停留时长。
- 数据只存本机（`activity_daily.json` / `usage_activity.json`），不上传；旧版文件里若还有历史外部 App 字段，仍可无损解码，但不再写入、不再展示。
- 首次使用需要在系统弹窗里允许「运动与健身」；模拟器或不支持的手机会显示授权引导，不影响其他功能。

### 字号规范（全站唯一来源）

`GameMate/Core/Theme.swift` 的 `GMType` 是唯一字号来源，页面里不再散落 `.system(size:)`。层级严格单调递减，且支持 Dynamic Type 相对缩放：

| 语义 | 字号 / 字重 | 用途 |
| --- | --- | --- |
| `pageTitle` | 30pt Bold | 页面主标题（今天 / 探索 / 足迹） |
| `compactPageTitle` | 20pt Semibold | 详情页 / 语音页紧凑页头 |
| `kpi` | 27pt Bold 等宽数字 | 步数、分钟、温度等核心数字 |
| `sectionTitle` | 17pt Semibold | 所有区块标题（今日画布、使用分布、长期偏好…） |
| `cardTitle` | 16pt Semibold | 所有卡片 / 弹窗标题，永远 ≥ 正文 |
| `body` | 15pt Regular | 正文、对话气泡、摘要、设置说明 |
| `control` | 14pt Medium | 主按钮、分段控件、输入条 |
| `compactControl` | 13pt Medium | 卡片内紧凑短按钮 |
| `meta` | 13pt Regular | 来源、时间、次级元信息 |
| `microBadge` | 11pt Monospaced Semibold | 仅限 `#01` / `LIVE` / `TOP 1` 这类极短徽章 |

图标字形单独走 `Font.gmIcon(_:weight:)`，不占用文字标尺；`TypographyScaleTests` 会断言上述层级与下限，防止后续迭代把标题改小。
## 数据接口说明与失效风险

这些接口都是公开的、无需 Key 的，优点是零配置，缺点是对方随时可能调整：

- **天气**：Open-Meteo 的 `v1/forecast` 和 `air-quality-api`（US AQI），两者都无需 Key；空气质量拿不到时卡片显示 `--`，不影响其他数据。注意 GitHub Actions 的 runner 连不上 `api.open-meteo.com`（实测 `http=000`、40 秒超时），所以 CI 截图里首页用 `-mockWeather` 的固定数据，只验证排版不验证接口。
- **GitHub Trending**：官方没有 API，这里是解析 `github.com/trending` 的 HTML；如果页面结构变了会自动退化到 GitHub Search API（近 7 天新建的高星仓库）。未登录的 Search API 限速 10 次/分钟。
- **App Store 榜单**：用的是 `itunes.apple.com/.../rss/.../genre=6014` 这个老接口，部分区域可能已停用；免费榜会退回 Apple Marketing Tools 的 RSS 并按「游戏」分类过滤，畅销榜没有公开替代品，失效时页面会提示错误。
- **Steam**：`store.steampowered.com/api/featuredcategories`，非官方但长期稳定。
- **微博 / 知乎热搜**：都是非公开接口，需要浏览器 UA 和 Referer。知乎要注意域名——`www.zhihu.com/api/v3/...` 会返回 401，只有移动端的 `api.zhihu.com/topstory/hot-lists` 不需要登录。
- **Hacker News**：Algolia 搜索 API，公开无限量（有软限速）。
- **音乐资料库**：只能播放用户**已下载**到本机的歌曲（Apple Music 在线串流不在权限范围内），需要用户同意媒体库权限。

## 目录结构

```
GameMate/
├── GameMate.xcodeproj/           # Xcode 16 工程
├── project.yml                   # 备用：XcodeGen 配置
├── GameMate/
│   ├── App/                      # 入口 RootView（三画布 + 全屏对话页）
│   ├── Core/                     # 雾光 Mist 色板/材质/远山背景/通用组件/格式化
│   ├── Models/                   # 待办 / 新闻 / 榜单 / 天气 / 10 类卡片 / 动作收据
│   ├── Services/                 # 各接口的请求与解析、模型提供商适配（AIProvider）、本地存储、播放器、Ask 上下文
│   ├── Views/                    # 今天 / 探索 / 足迹 + 对话页 + 10 类卡片 + 设置
│   └── Assets.xcassets/
├── design-system/                # 苔原绿设计规范与高保真原型
├── GameMateTests/                # 工具注册表、卡片/收据编解码、解析器等单测
└── README.md
```

## 可以继续加的东西

- 把「助手动作」收据做成可筛选的审计视图（按待办/日记/日历分）
- 把榜单缓存到本地，离线时也能看上一次的结果
- 对话页的跨页上下文再扩一层：长按聊天消息即可「带着这段去问」