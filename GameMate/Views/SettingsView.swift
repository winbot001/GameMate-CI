import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// 设置：系统 insetGrouped 卡片，默认全部收起，只露一行摘要
struct SettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var editing = false
    @State private var showAppearance = true
    @State private var showAssistant = false
    @State private var showVoice = false
    @State private var showPlace = false
    @State private var showData = false
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var habitReminders = HabitReminderStore.shared
    @State private var showHabitPrimer = false
    @State private var pendingHabitSlot: HabitReminderSlot?
    /// 全局降频手动恢复后刷新一次；ProactiveBus 不是 Observable，用它触发重算
    @State private var budgetRevision = 0

    @State private var showTavily = false
    @State private var showIFlytek = false
    @State private var showDiagnostics = false

    @State private var showVolcano = false
    @State private var scheduled = ScheduledTaskStore.shared
    @State private var volcanoAppID = ""
    @State private var volcanoToken = ""
    @State private var volcanoSaved = false
    @State private var volcanoTesting = false
    @State private var volcanoMessage: String?

    @State private var query = ""
    @State private var results: [GeocodeSuggestion] = []
    @State private var searching = false
    @State private var searchError: String?

    @State private var apiKeyDraft = ""
    @State private var hasAssistantKey = false
    @State private var tavilyDraft = ""
    @State private var hasTavilyKey = false
    @State private var memoryCount = 0
    @State private var showMemoryCenter = false
    /// 用户自己立的规矩：条数直接读存储，改完回来立刻同步
    @State private var userRules = UserRuleStore.shared
    @State private var chatPhotoItem: PhotosPickerItem?
    @State private var testingKey = false
    @State private var keyTestResult: String?
    @State private var keyTestOK = false

    @State private var iflytekAppID = ""
    @State private var iflytekKeyDraft = ""
    @State private var iflytekSecretDraft = ""
    @State private var iflytekVoice = "x4_yezi"
    @State private var iflytekSaved = false
    @State private var iflytekMessage: String?
    @State private var speech = SpeechSpeaker()
    @StateObject private var location = LocationProvider()
    @State private var backupURL: URL?
    @State private var exportingBackup = false
    @State private var restoringBackup = false
    @State private var importingBackup = false
    @State private var backupMessage: String?
    @State private var syncingCalendar = false
    @State private var calendarMessage: String?

    var body: some View {
        NavigationStack {
            List {
                editLockSection
                notificationSection
                habitReminderSection
                knowledgeSection
                cloudSection
                proactiveSection

                Group {
                    appearanceSection
                    assistantSection
                    voiceSection
                    volcanoSection
                    placeSection
                    dataSection
                }
                .disabled(!editing)
            }
            .listStyle(.insetGrouped)
            .listRowBackground(GlassSoft.glassFill)
            .listRowSeparatorTint(Theme.stroke)
            .listSectionSpacing(8)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppBackground())
            .onChange(of: scenePhase) { _, phase in
                // 从系统设置返回时刷新通知权限状态
                if phase == .active {
                    Task { await refreshNotificationStatus() }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: chatPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        ChatBackground.shared.save(image)
                    }
                    chatPhotoItem = nil
                }
            }
            .task {
                refreshAssistantKeyState()
                hasTavilyKey = KeychainStore.read(AssistantViewModel.tavilyKeyName) != nil
                memoryCount = MemoryHub.shared.memoryFacts().count
                await refreshNotificationStatus()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        // 填了 Key 直接点完成时按保存处理
                        if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            saveAssistantKey()
                        }
                        if !tavilyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            saveTavilyKey()
                        }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
        .alert("开启三时段提醒？", isPresented: $showHabitPrimer) {
            Button("开启") { enablePendingHabitReminder() }
            Button("以后再说", role: .cancel) { pendingHabitSlot = nil }
        } message: {
            Text("07:30 说一句早安，12:30 问一句状态，21:30 把微日记草稿收进来。只在本机排程，随时可以关掉。")
        }
        .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                Task {
                    restoringBackup = true
                    defer { restoringBackup = false }
                    do {
                        let restored = try await BackupBuilder.restore(from: url, todos: todos, diary: diary)
                        backupMessage = "已恢复 \(restored.diaries) 篇日记、\(restored.todos) 条待办、\(restored.scheduledTasks) 个定时任务、\(restored.images) 张图片、\(restored.memories) 条记忆、\(restored.conversations) 段对话"
                    } catch {
                        backupMessage = FriendlyError.text(error)
                    }
                }
            case .failure(let error):
                backupMessage = FriendlyError.text(error)
            }
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAppearance) {
                Picker("外观", selection: settings.binding(\.appearance)) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                ChatThemeSwatches()

                PhotosPicker(selection: $chatPhotoItem, matching: .images) {
                    Label(
                        ChatBackground.shared.image == nil ? "用相册图片作聊天背景" : "换一张聊天背景",
                        systemImage: "photo"
                    )
                }

                if ChatBackground.shared.image != nil {
                    Button("移除背景图", role: .destructive) {
                        ChatBackground.shared.remove()
                    }
                }
            } label: {
                sectionLabel("外观", icon: "paintbrush", summary: settings.appearance.title)
            }
        }
    }

    // MARK: - 编辑锁

    private var editLockSection: some View {
        Section {
            Toggle(isOn: $editing) {
                Label(
                    editing ? "编辑模式已开启" : "设置已锁定",
                    systemImage: editing ? "lock.open.fill" : "lock.fill"
                )
            }
            .tint(Theme.accent)
        } footer: {
            Text(editing
                 ? "可以修改设置；关闭这个开关或离开设置页后会重新锁定。"
                 : "锁定状态只能查看，避免误触修改或清除 Key、备份、位置等设置。")
        }
    }

    // MARK: - 本地资料库（Phase 3）

    /// 从设置页也能进资料库，和「足迹 → 我们」两个入口指向同一个页面。
    private var knowledgeSection: some View {
        Section {
            NavigationLink {
                KnowledgeBaseView()
            } label: {
                sectionLabel(
                    "资料库",
                    icon: "books.vertical",
                    summary: knowledgeSummary
                )
            }
        }
    }

    private var knowledgeSummary: String {
        let stats = KnowledgeLibrary.shared.statistics
        return stats.isEmpty ? "还没有收进资料" : stats.headline
    }

    // MARK: - 云端引擎（Phase 4）

    /// 腾讯云 Hermes 云端引擎的入口。没配对时这一行只说「可配置」，
    /// 一旦配对成功，对话顶栏与深度任务里才会出现「本地 / 云端」切换。
    private var cloudSection: some View {
        Section {
            NavigationLink {
                CloudBridgeSettingsView()
            } label: {
                sectionLabel(
                    "云端引擎",
                    icon: "cloud",
                    summary: cloudSummary
                )
            }
        } footer: {
            Text("纯公网 IP + 自签证书指纹 Pinning 直连腾讯云 Hermes。不配对时 App 全部能力照旧在本机跑。")
        }
    }

    private var cloudSummary: String {
        let config = CloudBridgeConfig.shared
        if config.isReady { return "已配对 · 深度任务可走云端" }
        if config.isMissingCredentials { return "凭据丢了，需要重新配对" }
        return "未配对 · 可选"
    }

    // MARK: - 主动消息

    private var proactiveSection: some View {
        Section {
            NavigationLink {
                ProactiveCenterContent()
            } label: {
                sectionLabel("主动消息", icon: "bell.badge", summary: proactiveSummary)
            }
        }
    }

    private var proactiveSummary: String {
        var parts: [String] = []
        if settings.morningBrief { parts.append("早 7:30") }
        if settings.middayBrief { parts.append("午 12:30") }
        if settings.eveningBrief { parts.append("晚 21:30") }
        if !scheduled.tasks.isEmpty { parts.append("\(scheduled.tasks.count) 个任务") }
        return parts.isEmpty ? "未开启" : parts.joined(separator: " · ")
    }

    // MARK: - 助手

    private var assistantSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAssistant) {
                // macOS 风格分段选择器：DeepSeek / 智谱 BigModel（免费）
                Picker("模型提供商", selection: settings.binding(\.aiProvider)) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(provider.segmentTitle).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: settings.aiProvider) { _, provider in
                    refreshAssistantKeyState()
                    apiKeyDraft = ""
                    keyTestResult = nil
                    NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
                    AppLog.info("切换到模型提供商：\(provider.title)")
                }

                HStack {
                    Text("状态")
                    Spacer()
                    Text(hasAssistantKey ? "已配置" : "未配置")
                        .foregroundStyle(Theme.secondaryText)
                }

                HStack(spacing: Space.s) {
                    SecureField(
                        hasAssistantKey ? "已保存，可填新的覆盖" : settings.aiProvider.keyPlaceholder,
                        text: $apiKeyDraft
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                    Button("保存") { saveAssistantKey() }
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)

                    Button(testingKey ? "测试中" : "测试连接") {
                        Task { await testAssistantKey() }
                    }
                    .disabled(testingKey || (!hasAssistantKey && apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty))
                }

                if let keyTestResult {
                    Text(keyTestResult)
                        .font(.gmMeta)
                        .foregroundStyle(keyTestOK ? Theme.accentText : Theme.warning)
                }

                // 两家 Key 存各自的 Keychain 槽位，切换提供商不会互相覆盖
                Text("\(settings.aiProvider.title) 的 Key 单独存在本机 Keychain 里，切回另一家不用重填。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)

                if let console = settings.aiProvider.consoleURL {
                    Link(destination: console) {
                        Label(
                            "去 \(settings.aiProvider.consoleTitle) 控制台获取 API Key",
                            systemImage: "arrow.up.right.square"
                        )
                        .font(.gmMeta)
                    }
                }

                if hasAssistantKey {
                    Button("清除 \(settings.aiProvider.title) Key", role: .destructive) {
                        clearAssistantKey()
                    }
                }

                // 模型选择：智谱给预设 + 自定义；DeepSeek 给官方模型预设
                if settings.aiProvider == .zhipu {
                    HStack {
                        Text("模型")
                        Spacer()
                        Menu {
                            ForEach(AIProvider.zhipu.presetModels, id: \.self) { model in
                                Button {
                                    settings.zhipuModel = model
                                    settings.save()
                                    keyTestResult = nil
                                } label: {
                                    if AIProvider.zhipu.resolveModel(settings.zhipuModel) == model {
                                        Label(model, systemImage: "checkmark")
                                    } else {
                                        Text(model)
                                    }
                                }
                            }
                        } label: {
                            Text(AIProvider.zhipu.resolveModel(settings.zhipuModel))
                                .foregroundStyle(Theme.accentText)
                        }
                    }

                    TextField("自定义模型 ID，比如 glm-4-flash-250414", text: settings.binding(\.zhipuModel))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.gmBody)

                    Text("glm-4-flash 是免费默认模型；智谱上新免费模型时直接填模型 ID。留空会回退到 glm-4-flash。")
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    HStack {
                        Text("模型")
                        Spacer()
                        Menu {
                            ForEach(AIProvider.deepseek.presetModels, id: \.self) { model in
                                Button {
                                    settings.deepseekModel = model
                                    settings.save()
                                    keyTestResult = nil
                                } label: {
                                    if AIProvider.deepseek.resolveModel(settings.deepseekModel) == model {
                                        Label(model, systemImage: "checkmark")
                                    } else {
                                        Text(model)
                                    }
                                }
                            }
                        } label: {
                            Text(AIProvider.deepseek.resolveModel(settings.deepseekModel))
                                .foregroundStyle(Theme.accentText)
                        }
                    }
                }

                HStack {
                    Text("称呼")
                    Spacer()
                    TextField("留空不称呼", text: settings.binding(\.assistantName))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                }

                DisclosureGroup(isExpanded: $showTavily) {
                    HStack(spacing: Space.s) {
                        SecureField(hasTavilyKey ? "已保存，可填新的覆盖" : "tvly-...", text: $tavilyDraft)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("保存") { saveTavilyKey() }
                            .disabled(tavilyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if hasTavilyKey {
                        Button("清除 Tavily Key", role: .destructive) {
                            clearTavilyKey()
                        }
                    }
                } label: {
                    Text("联网搜索 Key")
                }

                // 记忆独立成页：这里只留入口和条数，计数与记忆中心同口径（排除 hidden）
                Button {
                    showMemoryCenter = true
                } label: {
                    HStack {
                        Text("鲸记得什么")
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("\(memoryCount) 条")
                            .foregroundStyle(Theme.secondaryText)
                        Image(systemName: "chevron.right")
                            .font(.gmIcon(12, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $showMemoryCenter, onDismiss: {
                    memoryCount = MemoryHub.shared.memoryFacts().count
                }) {
                    MemoryCenterView()
                }

                // 「我们」：用户自己立的规矩，透明可见、可关可删
                NavigationLink {
                    UserRulesView()
                } label: {
                    HStack {
                        Text("我的规则")
                        Spacer()
                        Text("\(userRules.rules.count) 条")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }

                // S2 写操作策略：说清楚哪些直接执行、哪些要确认
                Text("写操作规则：新增类（待办、日记、闹钟、定时任务、记忆、日程）直接执行，并在 4 秒内可撤销；删除类必须二次确认，执行后同样留收据。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
            } label: {
                sectionLabel(
                    "助手",
                    icon: "sparkles",
                    summary: hasAssistantKey ? "\(settings.aiProvider.segmentTitle) · 已配置" : "未配置"
                )
            }
        }
    }

    // MARK: - 语音

    private var voiceSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showVoice) {
                HStack {
                    Text("讯飞合成")
                    Spacer()
                    Text(iflytekSaved ? iflytekVoice : "系统朗读")
                        .foregroundStyle(Theme.secondaryText)
                }

                Button("试听") {
                    speech.speak("你好，我是鲸。今天也要好好生活。")
                }
                .disabled(!iflytekSaved)

                DisclosureGroup(isExpanded: $showIFlytek) {
                    fieldRow("APPID", text: $iflytekAppID, secure: false, placeholder: "759bf267")
                    fieldRow("APIKey", text: $iflytekKeyDraft, secure: true, placeholder: iflytekSaved ? "已保存" : "32 位字符")
                    fieldRow("APISecret", text: $iflytekSecretDraft, secure: true, placeholder: iflytekSaved ? "已保存" : "32 位字符")
                    fieldRow("发音人", text: $iflytekVoice, secure: false, placeholder: "x4_yezi")

                    HStack(spacing: Space.m) {
                        Button("保存") { saveIFlytek() }
                            .disabled(iflytekAppID.trimmingCharacters(in: .whitespaces).isEmpty)
                        if iflytekSaved {
                            Button("清除", role: .destructive) { clearIFlytek() }
                        }
                        Spacer()
                    }

                    if let iflytekMessage {
                        Text(iflytekMessage)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.accentText)
                    }
                } label: {
                    Text("配置讯飞语音")
                }
                .onAppear { loadIFlytek() }
            } label: {
                sectionLabel("语音", icon: "waveform", summary: iflytekSaved ? iflytekVoice : "系统朗读")
            }
        }
    }

    // MARK: - 火山实时语音

    private var volcanoSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showVolcano) {
                fieldRow("APP ID", text: $volcanoAppID, secure: false, placeholder: "控制台 APP ID")
                fieldRow("Access Token", text: $volcanoToken, secure: true, placeholder: volcanoSaved ? "已保存" : "控制台 Access Token")

                HStack(spacing: Space.m) {
                    Button("保存") { saveVolcano() }
                    if volcanoSaved {
                        Button("清除", role: .destructive) { clearVolcano() }
                    }
                    Button(volcanoTesting ? "测试中…" : "测试连接") {
                        Task { await testVolcano() }
                    }
                    .disabled(volcanoTesting)
                    Spacer()
                }

                if let volcanoMessage {
                    Text(volcanoMessage)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.accentText)
                }

                Text("填好后「语音通话」走火山端到端实时语音；也可以由 Codemagic 在构建时注入。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.tertiaryText)
            } label: {
                sectionLabel(
                    "火山实时语音",
                    icon: "bolt.horizontal.circle",
                    summary: VolcanoConfig.isConfigured ? VolcanoConfig.sourceDescription : "未配置"
                )
            }
            .onAppear { loadVolcano() }
        }
    }

    private func fieldRow(_ label: String, text: Binding<String>, secure: Bool, placeholder: String) -> some View {
        HStack(spacing: Space.s) {
            Text(label)
            Spacer(minLength: Space.s)
            Group {
                if secure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .multilineTextAlignment(.trailing)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        }
    }

    // MARK: - 位置

    private var notificationSection: some View {
        Section {
            HStack {
                Text("通知权限")
                Spacer()
                Text(notificationStatusText)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
            }

            if notificationStatus == .notDetermined {
                Button("开启通知") {
                    Task {
                        _ = await HabitReminderPermission.request()
                        // 刚拿到权限时，把待办提醒、三时段提醒和已有定时任务立刻排上
                        await Reminders.sync(todos.items)
                        await HabitReminders.sync(todos: todos, diary: diary, settings: settings)
                        await scheduled.resyncNotifications()
                        await refreshNotificationStatus()
                    }
                }
            } else if notificationStatus == .denied {
                Button("去系统设置开启通知") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        } header: {
            Text("通知")
        } footer: {
            Text("三时段提醒、待办到期和定时任务到点会发通知；任务结果在打开 App 后生成。")
                .font(.gmBody)
        }
    }

    // MARK: - 三时段提醒

    private var habitReminderSection: some View {
        Section {
            if notificationStatus == .denied {
                // 权限被拒时不再显示「假开启」：开关一律置灰关掉，并给出唯一有用的下一步。
                VStack(alignment: .leading, spacing: 4) {
                    Label("系统通知被关掉了", systemImage: "bell.slash")
                        .font(.gmBody)
                    Text("下面三个时段现在是关的。去系统设置里打开通知，回来就能重新开。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("去系统设置开启通知") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }

            Toggle("07:30 早安简报", isOn: habitToggle(\.morningBrief, slot: .morning))
                .disabled(!HabitReminderToggleVisibility.isEditable(status: notificationStatus))
            Toggle("12:30 午间状态", isOn: habitToggle(\.middayBrief, slot: .midday))
                .disabled(!HabitReminderToggleVisibility.isEditable(status: notificationStatus))
            Toggle("21:30 夜间收录", isOn: habitToggle(\.eveningBrief, slot: .night))
                .disabled(!HabitReminderToggleVisibility.isEditable(status: notificationStatus))

            HStack {
                Text("静默时段")
                Spacer()
                Text("23:00–07:00")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
            }

            if let until = globalReducedUntil {
                // 全局降频（ProactiveBus.isReduced）也要能看见、能手动恢复。
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("主动消息已全局降频", systemImage: "bell.badge.slash")
                            .font(.gmBody)
                        Spacer()
                        Button("恢复") {
                            ProactiveBus.shared.resumeReduction()
                            budgetRevision += 1
                            GMHaptic.light()
                            Task { await HabitReminders.sync(todos: todos, diary: diary, settings: settings) }
                        }
                        .font(.gmCompactControl.weight(.semibold))
                    }
                    Text("简报和回访连续 3 次两小时内没回应，现在每天只发 1 条，\(Format.zhDay(until)) 自动恢复。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ForEach(pausedHabitSlots, id: \.self) { slot in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("\(slot.title)已降频暂停", systemImage: "bell.slash")
                            .font(.gmBody)
                        Spacer()
                        Button("恢复") {
                            habitReminders.resume(slot)
                            Task { await HabitReminders.sync(todos: todos, diary: diary, settings: settings) }
                        }
                        .font(.gmCompactControl.weight(.semibold))
                    }
                    if let until = habitReminders.pauseUntil(for: slot) {
                        Text("连续 3 次两小时内没点开，\(Format.zhDay(until)) 自动恢复。")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        } header: {
            Text("三时段提醒")
        } footer: {
            Text("时间固定为 07:30 / 12:30 / 21:30，每段每天最多一条；23:00–07:00 不排程、不发送。连续 3 次两小时内没点开会暂停这个时段 7 天，点开通知或从图标进 App 都算回应。")
                .font(.gmBody)
        }
    }

    /// 全局降频截止时间；没有降频返回 nil。`budgetRevision` 用来在手动恢复后触发重算。
    private var globalReducedUntil: Date? {
        _ = budgetRevision
        guard ProactiveBus.shared.isReduced() else { return nil }
        return ProactiveBus.shared.reducedUntil
    }

    private var pausedHabitSlots: [HabitReminderSlot] {
        habitReminders.pausedSlots(now: Date()).filter { slot in
            switch slot {
            case .morning: return settings.morningBrief
            case .midday: return settings.middayBrief
            case .night: return settings.eveningBrief
            }
        }
    }

    private func habitToggle(
        _ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>,
        slot: HabitReminderSlot
    ) -> Binding<Bool> {
        Binding(
            get: {
                // 系统通知被拒时，开关一律显示为关：不再出现「开着却永远收不到」的假开启。
                HabitReminderToggleVisibility.isOn(
                    stored: settings[keyPath: keyPath],
                    status: notificationStatus
                )
            },
            set: { value in
                guard HabitReminderToggleVisibility.isEditable(status: notificationStatus) else { return }
                guard value else {
                    settings[keyPath: keyPath] = false
                    settings.save()
                    Task { await HabitReminders.sync(todos: todos, diary: diary, settings: settings) }
                    return
                }

                // 第一次打开提醒：先说明用途，再弹系统授权。
                if notificationStatus == .notDetermined, !HabitReminderPermission.hasAsked {
                    pendingHabitSlot = slot
                    showHabitPrimer = true
                    return
                }

                settings[keyPath: keyPath] = true
                settings.save()
                Task {
                    if notificationStatus == .notDetermined {
                        let granted = await HabitReminderPermission.request()
                        if !granted {
                            settings[keyPath: keyPath] = false
                            settings.save()
                        }
                        await Reminders.sync(todos.items)
                        await refreshNotificationStatus()
                    }
                    await HabitReminders.sync(todos: todos, diary: diary, settings: settings)
                }
            }
        )
    }

    private func enablePendingHabitReminder() {
        guard let slot = pendingHabitSlot else { return }
        pendingHabitSlot = nil
        setHabitReminder(slot, enabled: true)
        Task {
            let granted = await HabitReminderPermission.request()
            if !granted {
                // 用户拒绝系统授权时把开关退回，避免「开着但收不到」的错觉。
                setHabitReminder(slot, enabled: false)
            }
            await Reminders.sync(todos.items)
            await HabitReminders.sync(todos: todos, diary: diary, settings: settings)
            await refreshNotificationStatus()
        }
    }

    private func setHabitReminder(_ slot: HabitReminderSlot, enabled: Bool) {
        switch slot {
        case .morning: settings.morningBrief = enabled
        case .midday: settings.middayBrief = enabled
        case .night: settings.eveningBrief = enabled
        }
        settings.save()
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized: return "已允许"
        case .provisional: return "静默允许"
        case .denied: return "已拒绝"
        case .notDetermined: return "未设置"
        default: return "受限"
        }
    }

    private func refreshNotificationStatus() async {
        let status = await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
        notificationStatus = status
    }

    private var placeSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showPlace) {
                Picker("定位方式", selection: locationModeBinding) {
                    Text("实时定位").tag(true)
                    Text("搜索定位").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if settings.useCurrentLocation {
                    HStack {
                        Text("定位权限")
                        Spacer()
                        Text(locationStatusText)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    HStack {
                        Text("当前位置")
                        Spacer()
                        Text(location.location == nil ? "获取中…" : "已获取")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    if let error = location.errorMessage {
                        Text(error)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.warning)
                    }

                    if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                        Button("去系统设置开启定位") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    } else if location.authorizationStatus == .notDetermined {
                        Button("请求定位授权") {
                            location.request()
                        }
                    }

                    Text("使用设备实时定位；未授权时会退回搜索定位里选择的城市。")
                        .font(.gmBody)
                        .foregroundStyle(Theme.tertiaryText)
                } else {
                    HStack(spacing: Space.s) {
                        TextField("搜索城市，如 上海 / Tokyo", text: $query)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await searchCity() } }
                        Button("搜索") { Task { await searchCity() } }
                    }

                    if searching {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("搜索中…").font(.gmMeta).foregroundStyle(Theme.secondaryText)
                        }
                    }

                    if let searchError {
                        Text(searchError)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.warning)
                    }

                    ForEach(results) { hit in
                        Button {
                            settings.place = hit.place
                            settings.save()
                            results = []
                            query = ""
                            hideKeyboard()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(hit.place.name)
                                    if !hit.subtitle.isEmpty {
                                        Text(hit.subtitle)
                                            .font(.gmMeta)
                                            .foregroundStyle(Theme.secondaryText)
                                    }
                                }
                                Spacer()
                                if hit.place == settings.place {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Theme.accentText)
                                }
                            }
                        }
                    }

                    HStack {
                        Text("当前城市")
                        Spacer()
                        Text(settings.place.isSet ? settings.place.name : "未选择")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    Text("搜索城市后，天气和附近地点都会使用这个位置。")
                        .font(.gmBody)
                        .foregroundStyle(Theme.tertiaryText)
                }
            } label: {
                sectionLabel("位置", icon: "location", summary: placeSummary)
            }
        }
    }

    private var locationModeBinding: Binding<Bool> {
        Binding(
            get: { settings.useCurrentLocation },
            set: { realtime in
                settings.useCurrentLocation = realtime
                settings.save()
                if realtime { location.request() }
            }
        )
    }

    private var placeSummary: String {
        guard settings.useCurrentLocation else {
            return settings.place.isSet ? settings.place.name : "搜索定位"
        }
        switch location.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            return location.location == nil ? "实时定位（获取中）" : "实时定位"
        case .denied, .restricted:
            return "实时定位（未授权）"
        case .notDetermined:
            return "实时定位（待授权）"
        @unknown default:
            return "实时定位"
        }
    }

    private var locationStatusText: String {
        switch location.authorizationStatus {
        case .notDetermined: return "未请求"
        case .authorizedWhenInUse: return "使用 App 期间"
        case .authorizedAlways: return "始终"
        case .denied: return "已拒绝"
        case .restricted: return "受限制"
        @unknown default: return "未知"
        }
    }

    // MARK: - 数据与隐私

    private var dataSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showData) {
                Button {
                    Task {
                        exportingBackup = true
                        defer { exportingBackup = false }
                        backupURL = await BackupBuilder.makeFile(todos: todos.items, diary: diary.entries)
                        backupMessage = backupURL == nil ? "备份生成失败，稍后再试" : nil
                    }
                } label: {
                    Label(exportingBackup ? "正在生成备份…" : "生成备份文件", systemImage: "externaldrive")
                }
                .disabled(exportingBackup)

                if let backupURL {
                    ShareLink(item: backupURL) {
                        Label("分享备份文件", systemImage: "square.and.arrow.up")
                    }
                }

                Button {
                    backupMessage = nil
                    importingBackup = true
                } label: {
                    Label(restoringBackup ? "正在恢复备份…" : "从备份恢复", systemImage: "arrow.down.doc")
                }
                .disabled(restoringBackup)

                if let backupMessage {
                    Text(backupMessage)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }

                Button {
                    Task { await syncTodosToCalendar() }
                } label: {
                    Label(syncingCalendar ? "正在写入日历…" : "把待办写入系统日历", systemImage: "calendar.badge.plus")
                }
                .disabled(syncingCalendar)

                if let calendarMessage {
                    Text(calendarMessage)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }

                Text("只写入有截止时间、还没完成的待办；重复待办会写成重复事件。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.tertiaryText)

                Text("对话会发给当前选择的模型提供商（DeepSeek 或智谱 BigModel），联网搜索会发给 Tavily，朗读文字会发给讯飞。其余数据只留在本机。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)

                DisclosureGroup(isExpanded: $showDiagnostics) {
                    if FileManager.default.fileExists(atPath: AppLog.fileURL.path) {
                        ShareLink(item: AppLog.fileURL) {
                            Label("导出诊断日志", systemImage: "square.and.arrow.up")
                        }
                        Button("清空日志", role: .destructive) {
                            AppLog.clear()
                        }
                    } else {
                        Text("暂无日志")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                } label: {
                    Text("诊断日志")
                }
            } label: {
                sectionLabel("数据与隐私", icon: "lock.shield", summary: "备份 · 版本 \(Self.appVersion)")
            }
        }
    }

    private static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version)（\(build)）"
    }

    // MARK: - 小件

    private func sectionLabel(_ title: String, icon: String, summary: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.gmIcon(14, weight: .medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: 22)

            Text(title)

            Spacer(minLength: Space.s)

            Text(summary)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
        }
    }

    // MARK: - 绑定与动作

    /// 当前提供商在 Keychain 里是否已经有 Key
    private func refreshAssistantKeyState() {
        hasAssistantKey = KeychainStore.read(settings.aiProvider.keychainKey) != nil
    }

    /// 按当前提供商存进各自独立的 Keychain 槽位
    private func saveAssistantKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let provider = settings.aiProvider
        let saved = KeychainStore.save(trimmed, for: provider.keychainKey)
        apiKeyDraft = ""
        hasAssistantKey = saved
        keyTestOK = saved
        keyTestResult = saved
            ? "已保存到 \(provider.title) 的独立 Keychain 槽位"
            : "保存失败，请重试"
        if saved {
            NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
        }
    }

    private func clearAssistantKey() {
        KeychainStore.delete(settings.aiProvider.keychainKey)
        hasAssistantKey = false
        apiKeyDraft = ""
        keyTestResult = nil
        NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
    }

    private func loadIFlytek() {
        let saved = IFlytekCredentials.load()
        iflytekAppID = KeychainStore.read("iflytek.appid") ?? saved?.appID ?? ""
        iflytekVoice = KeychainStore.read("iflytek.voice") ?? saved?.voice ?? "x4_yezi"
        iflytekSaved = saved != nil
    }

    private func saveIFlytek() {
        let appid = iflytekAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appid.isEmpty else { return }
        KeychainStore.save(appid, for: "iflytek.appid")

        let key = iflytekKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            KeychainStore.save(key, for: "iflytek.apikey")
            iflytekKeyDraft = ""
        }

        let secret = iflytekSecretDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            KeychainStore.save(secret, for: "iflytek.apisecret")
            iflytekSecretDraft = ""
        }

        let voice = iflytekVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        KeychainStore.save(voice.isEmpty ? "x4_yezi" : voice, for: "iflytek.voice")

        loadIFlytek()
        iflytekMessage = iflytekSaved ? "已保存，点「试听」听听效果" : "还缺 APIKey 或 APISecret"
    }

    private func clearIFlytek() {
        ["iflytek.appid", "iflytek.apikey", "iflytek.apisecret", "iflytek.voice"].forEach(KeychainStore.delete)
        iflytekAppID = ""
        iflytekKeyDraft = ""
        iflytekSecretDraft = ""
        iflytekVoice = "x4_yezi"
        loadIFlytek()
        iflytekMessage = iflytekSaved ? "本机覆盖已清除，仍在用构建配置" : "已清除"
    }

    private func loadVolcano() {
        volcanoAppID = VolcanoConfig.appID ?? ""
        volcanoToken = ""
        volcanoSaved = VolcanoConfig.hasManualCredentials
    }

    private func saveVolcano() {
        let id = volcanoAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = volcanoToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !token.isEmpty else {
            volcanoMessage = "APP ID 和 Access Token 都要填"
            return
        }

        let saved = VolcanoConfig.save(appID: id, accessToken: token)
        volcanoToken = ""
        loadVolcano()
        volcanoMessage = saved
            ? "已保存，语音通话会优先用火山实时语音"
            : "保存失败，可能是 Keychain 不可用；可以用构建注入"
    }

    private func clearVolcano() {
        VolcanoConfig.clear()
        volcanoToken = ""
        volcanoMessage = VolcanoConfig.isConfigured
            ? "已清除手动填写，当前改用 App 内置凭证"
            : "已清除，语音通话回到原来的识别 + 朗读"
        loadVolcano()
    }

    private func testVolcano() async {
        let id = volcanoAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = volcanoToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let appID = id.isEmpty ? (VolcanoConfig.appID ?? "") : id
        let accessToken = token.isEmpty ? (VolcanoConfig.accessToken ?? "") : token
        guard !appID.isEmpty, !accessToken.isEmpty else {
            volcanoMessage = "请先填写 APP ID 和 Access Token"
            return
        }

        volcanoTesting = true
        defer { volcanoTesting = false }
        volcanoMessage = await VolcanoRealtimeService.testConnection(
            appID: appID,
            accessToken: accessToken
        )
    }

    @MainActor
    private func syncTodosToCalendar() async {
        syncingCalendar = true
        defer { syncingCalendar = false }

        guard await CalendarWriter.requestAccess() else {
            calendarMessage = "没有日历权限，请在系统设置里允许「鲸」写入日历"
            return
        }

        let pending = todos.items.filter { !$0.isDone && $0.dueDate != nil }
        guard !pending.isEmpty else {
            calendarMessage = "没有带截止时间的待办"
            return
        }

        var written = 0
        var failed = 0
        for item in pending {
            do {
                let identifier = try await CalendarWriter.sync(item)
                var updated = item
                updated.calendarEventID = identifier
                todos.update(updated)
                written += 1
            } catch {
                failed += 1
            }
        }
        calendarMessage = failed == 0
            ? "已写入 \(written) 条待办"
            : "写入 \(written) 条，失败 \(failed) 条"
    }

    private func saveTavilyKey() {
        let trimmed = tavilyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        hasTavilyKey = KeychainStore.save(trimmed, for: AssistantViewModel.tavilyKeyName)
        if hasTavilyKey {
            tavilyDraft = ""
            NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
        }
    }

    private func clearTavilyKey() {
        KeychainStore.delete(AssistantViewModel.tavilyKeyName)
        hasTavilyKey = false
        tavilyDraft = ""
        NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
    }

    private func testAssistantKey() async {
        let provider = settings.aiProvider
        let typed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = typed.isEmpty
            ? (KeychainStore.read(provider.keychainKey) ?? "")
            : typed
        guard !candidate.isEmpty else {
            keyTestOK = false
            keyTestResult = "先填 \(provider.title) API Key 再测试"
            return
        }
        let model = provider == .zhipu
            ? AIProvider.zhipu.resolveModel(settings.zhipuModel)
            : AIProvider.deepseek.resolveModel(settings.deepseekModel)

        testingKey = true
        keyTestResult = nil
        do {
            // max_tokens: 8 的极简探测，能看到真实延迟
            let result = try await DeepSeekService.probe(
                provider: provider,
                model: model,
                apiKey: candidate
            )
            keyTestOK = true
            keyTestResult = "连接正常 · \(Int((result.latency * 1000).rounded())) ms · \(result.reply)"
        } catch {
            keyTestOK = false
            keyTestResult = DeepSeekService.friendlyMessage(
                for: error,
                provider: provider,
                model: model
            )
        }
        testingKey = false
    }

    private func searchCity() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        hideKeyboard()
        searching = true
        searchError = nil
        do {
            let hits = try await WeatherService.geocode(query: text)
            results = hits
            if hits.isEmpty {
                searchError = "没有找到「\(text)」，换个写法再试"
            }
        } catch {
            results = []
            searchError = FriendlyError.text(error)
        }
        searching = false
    }
}
