import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// 按使用目的进入二级页，编辑锁只控制可改写的设置。
struct SettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var editing = false
    @State private var cityRequest = 0
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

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
    @State private var volcanoTTSTesting = false
    @State private var volcanoTTSMessage: String?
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
                Section("日常") {
                    settingsLink("外观与聊天背景", icon: "paintbrush", summary: settings.appearance.title) {
                        appearanceSection
                    }
                    settingsLink("天气与位置", icon: "location", summary: placeSummary) {
                        placeSection
                    }
                    NavigationLink {
                        List {
                            notificationSection
                            proactiveSection
                        }
                        .navigationTitle("提醒与任务")
                    } label: {
                        sectionLabel("提醒与任务", icon: "bell", summary: notificationStatusText)
                    }
                }

                Section("鲸") {
                    settingsLink("模型与联网", icon: "sparkles", summary: settings.aiProvider.segmentTitle) {
                        assistantSection
                    }
                    NavigationLink {
                        List {
                            voiceSection
                            editLockSection
                            volcanoSection.disabled(!editing)
                        }
                        .navigationTitle("朗读与通话")
                        .scrollDismissesKeyboard(.interactively)
                    } label: {
                        sectionLabel("朗读与通话", icon: "waveform", summary: SpeechEnginePlan.current.summary)
                    }
                    Button { showMemoryCenter = true } label: {
                        sectionLabel("记忆中心", icon: "brain.head.profile", summary: "\(memoryCount) 条")
                    }
                    .buttonStyle(.plain)
                    NavigationLink { UserRulesView() } label: {
                        sectionLabel("我的规则", icon: "list.bullet", summary: "\(userRules.rules.count) 条")
                    }
                }

                knowledgeSection
                Section("数据") {
                    settingsLink("备份与隐私", icon: "lock.shield", summary: Self.appVersion) {
                        dataSection
                    }
                }
                cloudSection
            }
            .listStyle(.insetGrouped)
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
            .sheet(isPresented: $showMemoryCenter, onDismiss: {
                memoryCount = MemoryHub.shared.memoryFacts().count
            }) { MemoryCenterView() }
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
                    .disabled(restoringBackup || exportingBackup)
                }
            }
        }
        .interactiveDismissDisabled(restoringBackup || exportingBackup)
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
        .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                guard !restoringBackup, !exportingBackup else { return }
                restoringBackup = true
                Task {
                    defer { restoringBackup = false }
                    do {
                        let restored = try await BackupBuilder.restore(from: url, todos: todos, diary: diary)
                        backupMessage = "已恢复 \(restored.diaries) 篇日记、\(restored.todos) 条待办、\(restored.scheduledTasks) 个定时任务、\(restored.images) 张图片、\(restored.memories) 条记忆、\(restored.conversations) 段对话"
                        if !restored.skipped.isEmpty {
                            backupMessage?.append("，另有 \(restored.skipped.count) 项未恢复")
                        }
                        memoryCount = MemoryHub.shared.memoryFacts().count
                        backupURL = nil
                    } catch {
                        backupMessage = FriendlyError.text(error)
                    }
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    backupMessage = FriendlyError.text(error)
                }
            }
        }
    }

    // MARK: - 外观

    private func settingsLink<Content: View>(
        _ title: String, icon: String, summary: String, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        NavigationLink {
            List {
                editLockSection
                content().disabled(!editing)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
        } label: {
            sectionLabel(title, icon: icon, summary: summary)
        }
    }

    private var appearanceSection: some View {
        Section {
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
            Text(editing ? "关闭开关或离开设置后重新锁定。" : "开启编辑即可修改，离开设置后自动锁定。")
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

            // S2 写操作策略：说清楚哪些直接执行、哪些要确认
            Text("写操作规则：新增类（待办、日记、闹钟、定时任务、记忆、日程）直接执行，并在 4 秒内可撤销；删除类必须二次确认，执行后同样留收据。")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: - 语音

    private var voiceSection: some View {
        Section {
            HStack {
                Text("当前提供方")
                Spacer()
                Text(SpeechEnginePlan.current.summary)
                    .foregroundStyle(Theme.secondaryText)
            }

            Button("试听") {
                speech.speak("你好，我是鲸。今天也要好好生活。")
            }

            HStack(spacing: Space.m) {
                Button(volcanoTTSTesting ? "测试中…" : "测试火山合成") {
                    Task { await testVolcanoTTS() }
                }
                .disabled(volcanoTTSTesting || !VolcanoConfig.isConfigured)
                Spacer()
            }

            if let volcanoTTSMessage {
                Text(volcanoTTSMessage)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.accentText)
            }


            LabeledContent("实时通话", value: VolcanoConfig.isConfigured ? "火山 · 已就绪" : "本机识别与朗读")
            DisclosureGroup(isExpanded: $showIFlytek) {
                fieldRow("APPID", text: $iflytekAppID, secure: false, placeholder: "控制台 APPID")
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
                Text("自定义讯飞语音")
            }
            .disabled(!editing)
            .onAppear { loadIFlytek() }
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

                Text("有内置配置时可直接通话。这里可以设置自己的账号。")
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
                        _ = try? await UNUserNotificationCenter.current()
                            .requestAuthorization(options: [.alert, .sound, .badge])
                        // 刚拿到权限时，把待办提醒和已有定时任务立刻排上
                        await Reminders.sync(todos.items)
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
            Text("待办到期和定时任务到点会发通知；任务结果在打开 App 后生成。")
                .font(.gmBody)
        }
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
            Button {
                guard !exportingBackup, !restoringBackup else { return }
                exportingBackup = true
                Task {
                    defer { exportingBackup = false }
                    backupURL = await BackupBuilder.makeFile(todos: todos.items, diary: diary.entries)
                    backupMessage = backupURL == nil ? "备份生成失败，稍后再试" : nil
                }
            } label: {
                Label(exportingBackup ? "正在生成备份…" : "生成备份文件", systemImage: "externaldrive")
            }
            .disabled(exportingBackup || restoringBackup)

            if let backupURL, !exportingBackup, !restoringBackup {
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
            .disabled(restoringBackup || exportingBackup)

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

            Text("对话使用所选模型服务，联网搜索使用 Tavily。根据当前语音服务，朗读或通话可能由讯飞或火山处理。")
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
        }
    }

    private static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version)（\(build)）"
    }

    // MARK: - 小件

    private func sectionLabel(_ title: String, icon: String, summary: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(Theme.textPrimary)
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(Theme.accentText)
        }
        .frame(minHeight: 44)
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

    private func testVolcanoTTS() async {
        guard let appID = VolcanoConfig.appID,
              let accessToken = VolcanoConfig.accessToken else {
            volcanoTTSMessage = "还没有配置火山 APP ID / Access Token"
            return
        }
        volcanoTTSTesting = true
        defer { volcanoTTSTesting = false }
        let result = await VolcanoTTS.probe(appID: appID, accessToken: accessToken)
        volcanoTTSMessage = result.message
        if let audio = result.audio {
            speech.playPreview(audio)
        }
    }

    @MainActor
    private func syncTodosToCalendar() async {
        guard !syncingCalendar else { return }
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
        cityRequest += 1
        let request = cityRequest
        searching = !text.isEmpty
        results = []
        searchError = nil
        guard !text.isEmpty else { return }
        hideKeyboard()
        defer { if request == cityRequest { searching = false } }
        do {
            let hits = try await WeatherService.geocode(query: text)
            guard request == cityRequest, text == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            results = hits
            if hits.isEmpty { searchError = "没有找到「\(text)」，换个写法再试" }
        } catch {
            guard request == cityRequest else { return }
            searchError = FriendlyError.text(error)
        }
    }
}
