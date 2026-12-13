# 鲸（GameMate）

一个用 SwiftUI 写的 iOS 单机 App：AI 助手是主角，待办、天气、游戏新闻、大模型资讯、英伟达新闻、GitHub 热榜、手游免费/畅销榜、Steam 畅销榜、微博与知乎热搜、股市行情、本地音乐都是它可以调用、也能直出可视化卡片的能力模块。AI 助手支持 **DeepSeek** 与 **智谱 BigModel（GLM-4-Flash 免费模型）** 两家提供商，可随时切换；其余数据都来自公开免费接口，不需要注册任何东西。

## 界面结构（苔原绿 + Spotlight AI Dock）

从这一版起整体换成 **苔原绿（Tundra）** 质感：浅色画布 `#F2F4F1`、强调色 `#3C7D5E`、纯白卡片；深色画布 `#121614`、卡片 `#1D2420`。卡片统一 20pt 圆角，全站 SF Pro Rounded，明暗跟随系统；毛玻璃只留给浮层（Spotlight AI Dock、三段 Dock、AI 简报卡、Ask 面板、Toast），画布卡片不透明。

助手仍然是任何页面都能唤出的**常驻层**：底部三段悬浮 Dock 的正上方，常驻一条 **Spotlight 风格毛玻璃 AI Dock 输入条**（左 `⌘` 徽章 + 随页面切换的提示语 + 右侧实时 5 柱音频电平键）。点输入条打开全屏对话页，点/长按电平键直接进全屏实时语音；关掉回到原页面，滚动位置和状态都保留。

| 画布 | 内容 | 数据来源 |
| --- | --- | --- |
| 今天 | 玻璃态 AI 简报卡（帮我安排今天 / 为什么）、今日画布（到期待办两列、自选异动一行）、今日一刻（猜谜 / 摘抄 / 名句按日轮换）、鲸的记忆一行、主动消息细行 | 本地待办/日记/天气/行情汇总 |
| 探索 | AI 筛过的混合流：游戏与 AI 资讯、GitHub Trending、App Store 免费与畅销榜、Steam、微博与知乎热搜；每张卡都能「总结 / 问鲸 / 存待办」 | GameSpot / PC Gamer / RPS 的 RSS；量子位 RSS；GitHub Trending 页面解析；iTunes RSS（genre 6014）；Steam `featuredcategories`；微博 `ajax/side/hotSearch`；知乎 `api.zhihu.com/topstory/hot-lists` |
| 足迹 | **状态 / 待办 / 日记 / 动作** 四段：顶部先给「你这一天」时间故事与三个数字（周日换成「这一周」周结算卡），再进入状态仪表盘（步数、运动时长、已放下手机、最长专注、时间轴、使用分布，全部本机自动采集）；「第一次收藏册 / 怪事册 / 我们」从「鲸的记忆」进入；支持语音输入、图片、预览、系统日历写入 | CoreMotion（CMPedometer / CMMotionActivityManager）+ 本地 JSON（Application Support）+ 系统 Speech 框架 |
| Ask 常驻层 | 语音/文字对话，带跨页上下文（当前页面、正在看的文章/股票/待办/歌曲/今日活动），能查天气、定位、资讯、榜单，也能直接改待办、写日记、排日程；语音是**实时音量起伏的音频波形**（不是光球） | DeepSeek / 智谱 BigModel 的 OpenAI 兼容 `chat/completions` + 本地工具调用（function calling）；实时语音走火山引擎 |

音乐没有单独页签：正在播放时底部有一条跨页常驻的迷你播放条（今天 / 探索 / 足迹都在），点开是完整播放页（资料库里已下载的歌曲，或从「文件」导入的 mp3/flac）。GitHub 与 App Store 免费榜现在在探索页有入口，也可以直接问助手。

## 活人感 3.0（本轮体验层）

- **动效标尺**：`Core/GMotion.swift` 统一 instant / quick / standard / large / page / stagger 与回弹时机；`GMHaptic` 分 selection / light / soft / rigid，普通点击、滚动、输入不震。
- **早晚仪式**：5:00–10:00 首次打开只给「今天只有一件事」；21:00 后首次打开写 2–3 句带数字的「今天结束了」，收好后今天页进入静态态、Dock 收缩成一个小点。每时段每天最多一次，跳过次数静默记录。
- **足迹「你这一天」**：一句带数字的标题 + 4–6 个时间节点 + 步数 / 最长专注 / 放下手机三次数字；事件不足时用真实打开次数说「今天还没什么可讲的」。周日整段切换成「这一周」和周结算卡，可用 `ImageRenderer` 保存为图片。
- **鲸的记忆**：8 条「第一次」规则静默解锁，今天页底部只留一行小字；怪事册保存最近 20 条带证据原话的稳定小习惯，可逐条永久删除；「我们」页显示认识天数、聊过次数、记住的事和搞错次数。
- **今日一刻**：每日猜谜用真实步数先猜后揭晓，可划掉。
- **不完美 UI**：答不上来时留「这个我没查到好的，先记着」；发错的卡可撤回成灰色小条；连续三次「换一批」后收起入口。

## 多端入口（P2b 已上线）

- **今天一件事**只有一个决策源：今天页答案卡、早晚仪式、主屏 / 锁屏小组件、Siri 与快捷指令拿到同一个 id 和同一句话；完成后通过待办或 `OneThingManualDoneStore` 同步，不再各算各的。
- **小组件**：主屏中号 / 大号与锁屏小组件展示今天一件事、待办数、步数与最近未闭环；轻点完成会回写主 App。
- **灵动岛 / 实时活动**：正在专注或正在做的那件事会常驻在灵动岛，完成后自动收起。
- **Siri / 快捷指令**：「今天什么安排」「问鲸」「记一句」「完成今天那件事」「记日记」「记一条待办」都已上线。
- **12:30 的提醒统一叫「午间状态」**：只做状态校准，不再叫「午间一问」；通知 category / identifier 保持不变，旧排程升级后仍然可点。

天气用 Open-Meteo，支持按城市名搜索（中文亦可），也可用当前坐标定位；天气卡的入口在「今天」的 AI 简报卡右侧。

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
| 大模型资讯关键词 | App 内「设置 › 大模型资讯」，或 `SettingsStore` 默认值 |
| App Store 榜单区域 | App 内「设置 › 榜单区域」 |
| 配色 / 卡面 | `GameMate/Core/GlassSoftUI.swift`（唯一色板）与 `GameMate/Core/Theme.swift`（角色别名） |
| 10 类卡片的字段 | `GameMate/Models/ChatCard.swift` |
| 卡片长什么样、能点什么 | `GameMate/Views/AssistantCards.swift` |
| 写操作边界（直执 / 强确认） | `GameMate/Services/AssistantTool.swift` 的 `ToolAccess` 与各工具的 `dynamicAccess` |
| 助手的跨页上下文 | `GameMate/Services/AskContext.swift` + `AssistantContext.swift` |
| 活动监控 / 步数与运动 | `GameMate/Services/ActivityMonitorService.swift`、`AppUsageTracker.swift` |
| 全站字号规范 | `GameMate/Core/Theme.swift` 的 `GMType`（唯一字号来源）与 `DesignSystem.swift` |
| 三层记忆 / 提炼 | `GameMate/Services/AssistantMemory.swift`、`MemoryExtractor.swift` |
| 模型提供商 / Base URL / 模型与 Key 槽位 | `GameMate/Services/AIProvider.swift`、`DeepSeekService.swift`、`SettingsView` 的「助手」分组（`AIProviderTests.swift` 覆盖） |
| 去 AI 腔与性格滑块 | `GameMate/Models/AssistantPersona.swift` + `SettingsView` 的「鲸的性格」 |
| 实时波形 | `GameMate/Views/LiveAudioWaveformView.swift` |
| 待办存储位置 | `GameMate/Services/TodoStore.swift` |

## AI 助手怎么用

1. 二选一准备一个模型 Key：
   - **DeepSeek**：去 platform.deepseek.com 注册并创建 API Key（按量付费）；
   - **智谱 BigModel（免费）**：去 bigmodel.cn 注册，在控制台创建 API Key，内置免费模型 `glm-4-flash` 直接可用。
2. 想让它能联网搜索，再去 tavily.com 建一个 Key（每月 1000 次免费）
3. App 内「右上 More › 设置 › 助手」，顶部先选 **DeepSeek / 智谱 BigModel（免费）**，再粘贴对应的 Key → 保存 → 点「测试连接」确认可用（会显示真实延迟）；两家的 Key 存在各自独立的 Keychain 槽位，切换不会互相覆盖
4. 智谱可在「模型」里选预设（`glm-4-flash` / `glm-4-flash-250414` / `glm-4.5-flash` / `glm-4-air`），也可以直接填自定义模型 ID，适配智谱后续新上的免费模型
5. 任意页面点底栏中间的 AI 钮（或从页面顶部抓手下滑），直接打字；点输入框左边的麦克风说话，长按进实时语音

助手可调用的工具（共 23 个）：

| 工具 | 能干什么 | 读写 |
| --- | --- | --- |
| `web_search` | 联网搜索（Tavily）。新闻、价格、产品发布这类问题都走这里 | 读 |
| `fetch_url` | 读网页正文，搜索摘要不够细时用 | 读 |
| `get_weather` | 任意城市或默认城市的天气、体感、空气质量和三天预报 | 读 |
| `get_my_location` | 当前位置地址（需要定位权限），会出一张可导航的地点卡 | 读 |
| `search_nearby` | 按当前位置找附近的店/地点，返回名称、距离和地图 | 读 |
| `get_news` | 游戏新闻 / 大模型资讯 / 英伟达新闻，前三条直出资讯卡 | 读 |
| `get_rankings` | GitHub、手游免费榜、畅销榜、Steam、微博、知乎，直出榜单卡 | 读 |
| `get_stock` | 大盘、个股、自选、板块行情 | 读 |
| `read_diary` | 读最近几天的日记 | 读 |
| `plan_day` | 把一天排成日程提案卡（只生成提案，用户在卡上点「全部写入」才落库） | 读 |
| `get_activity_status` | 今日步数、步行/跑步/骑行/静止时长、当前运动状态、放下手机与最长专注、GameMate 使用分布（全部本机自动采集） | 读 |
| `control_music` | 暂停/继续/上一首/下一首/停止 | 读 |
| `open_screen` | 打开今天/探索/足迹/股票/实时语音/对话页 | 读 |
| `remember` | 记住用户偏好（设置页「鲸记得什么」可查看与删除） | 新增 |
| `manage_todos` | 查看待办、新增待办 | 新增 |
| `update_todo` | 完成 / 改期 / 删除待办 | 改·删 |
| `write_diary` | 把一段话写进今天日记 | 新增 |
| `manage_position` | 记录或清除持仓成本 | 改·删 |
| `set_alarm` | 一次性闹钟 / 提醒 | 新增 |
| `manage_alarms` | 查看或取消闹钟 | 读·删 |
| `schedule_task` | 每天/每周固定时间执行一段指令 | 新增 |
| `manage_scheduled_tasks` | 查看或删除定时任务 | 读·删 |
| `undo_last_action` | 撤销刚执行的一次写操作 | 写 |

### 写操作规则（S2）

- **新增类**（加待办、写日记、设闹钟、建定时任务、记记忆、记持仓、排日程）：**直接执行**，执行后立刻落一条收据，底部给 4 秒「撤销」条。
- **删除 / 清空 / 移出类**：**强确认 + 二次确认**，执行后同样留收据。
- 所有收据都写进 `Application Support/assistant_actions.json`，在「足迹 › 助手动作」可以长期回看与撤销。

Key 存在 iOS Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），DeepSeek 用 `deepseek.apiKey`、智谱用 `zhipu.apiKey` 两个独立槽位，不写进代码、不进 git、不同步 iCloud。语音用系统 Speech 框架，识别和播报都在本机完成，不上传音频。

对话会存到 `Application Support/assistant_chat.json`（保留最近 100 条），重启 App 还在。助手说「记住…」时写进 `assistant_memory_v2.json`，下次请求自动拼进 system prompt；「更多 › 鲸记得什么」能看到、能删除。注意只恢复对话文字，不恢复当时的工具结果——旧数据放久了会过时。

模型不再写死：`AIProvider` 统一管理提供商、Base URL、当前模型与 Keychain 槽位。DeepSeek 默认 `deepseek-chat`（`deepseek-reasoner` / `deepseek-flash` 也可选），Base 为 `https://api.deepseek.com`；智谱默认免费档 `glm-4-flash`，Base 为 `https://open.bigmodel.cn/api/paas/v4`，可自定义模型 ID。`AIRequestBuilder` 会按提供商清理请求体（空的 `tool_calls`、别家私有字段等），`AISSEAccumulator` 容错解析 SSE（空 `content`、缺失 `index`、只有 `usage` 的尾块）。可用性已用真实 key 验证过：工具调用往返、`content: null` 的 assistant 消息、`tool` 结果回传都能正常拿到回答。老用户升级后默认仍是 DeepSeek，原 Key 与配置完全不用动。

### 三层记忆：鲸眼里的你

- **长期偏好**（`longTerm`）：常驻城市、称呼、稳定喜好，一直带入对话；
- **近期惦记**（`recentFocus`）：最近在忙/在担心的事，默认 7 天自然淡出，可置顶或一键升级为长期偏好；
- **行为规律**（`patterns`）：鲸归纳的习惯，也存「少看这类」的负向关键词。

存储升级为 `Application Support/assistant_memory_v3.json`，旧版 `assistant_memory_v2.json` / `assistant_memory.json` 会自动迁移为「长期偏好」，不会丢数据。入口：任意页右上「更多 › 鲸记得什么」。长对话或写完日记后，鲸会在后台静默提炼 1 条新变化（30 分钟节流），并留一条可撤销收据。

### 鲸的性格

「设置 › 鲸的性格」有两个滑块：**回答长度**（极简短句 ↔ 详尽展开，默认偏简洁）与**聊天温度**（冷静参谋 ↔ 轻松搭子，默认温和）。对话与实时语音共用这套性格；「去 AI 腔」的表达规则始终生效（不许「您好 / 好的，已为您 / 希望这能帮到您 / 作为您的 AI 助手」这类话，默认 2–3 句先给判断）。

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
│   ├── Core/                     # 苔原绿色板/玻璃与不透明卡面/通用组件/格式化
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
- 收藏/关注某款游戏或某个仓库，让探索页按关注度重排
- 把榜单缓存到本地，离线时也能看上一次的结果
- 对话页的跨页上下文再扩一层：长按聊天消息即可「带着这段去问」