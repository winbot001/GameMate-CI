import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// 足迹里的设置与说明，保留已配置的模型、通知与隐私控制。
struct SettingsView: View {
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var scheduled = ScheduledTaskStore.shared
    @State private var sheet: SettingsSheet?
    @State private var apiKeyDraft = ""
    @State private var hasAssistantKey = false
    @State private var tavilyDraft = ""
    @State private var hasTavilyKey = false
    @State private var testingKey = false
    @State private var keyTestResult: String?
    @State private var keyTestOK = false
    /// 清除 Key 的二次确认（原来是一点就删的醒目红色按钮，太容易误触）
    @State private var confirmClearAssistantKey = false
    @State private var confirmClearTavilyKey = false
    @State private var memoryCount = 0
    @State private var rulesCount = 0
    @State private var backupURL: URL?
    @State private var exportingBackup = false
    @State private var restoringBackup = false
    @State private var importingBackup = false
    @State private var backupMessage: String?
    @State private var syncingCalendar = false
    @State private var confirmClearCache = false
    @State private var calendarMessage: String?

    /// 导航行只携带路由值。用户进入对应页面后，再开始读配置和加载系统服务。
    private enum Page: Hashable {
        case guide(WhaleGuide.SectionKind)
        case appearance, services, models, cloud, voice, widgets, place, share, backup, offline, about
    }

    private enum SettingsSheet: String, Identifiable {
        case memory, history, voiceHistory
        case briefing, reminders
        case actions
        case knowledge
        var id: String { rawValue }
    }

    var body: some View {
        let p = Mist.palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    shortcuts(p)
                    group("AI 与偏好", p) {
                        navRow("服务配置", icon: "checkmark.shield", summary: "查看模型、联网搜索与语音服务状态", p, .services)
                        navRow("模型与云端", icon: "sparkles", summary: modelSummary, p, .models)
                        Button { sheet = .memory } label: {
                            rowLabel("记忆与规则", icon: "brain.head.profile", summary: "\(memoryCount) 条记忆 · \(rulesCount) 条规则", p)
                        }
                        .buttonStyle(.plain)
                        navRow("语音与朗读", icon: "waveform", summary: "实时通话、语音合成与试听", p, .voice)
                    }
                    group("内容与通知", p) {
                        Button { sheet = .briefing } label: {
                            rowLabel("简报与订阅", icon: "doc.text", summary: BriefingInboxStore.shared.unreadCount > 0 ? "\(BriefingInboxStore.shared.unreadCount) 条未读" : "订阅主题与时间", p)
                        }
                        .buttonStyle(.plain)
                        Button { sheet = .reminders } label: {
                            rowLabel("提醒与自动化", icon: "bell.badge", summary: reminderSummary, p)
                        }
                        .buttonStyle(.plain)
                        navRow("小组件与 Siri", icon: "square.grid.2x2", summary: "4 个快捷指令 · 今日名句/待办/未读简报", p, .widgets)
                    }
                    group("数据与隐私", p) {
                        Button { sheet = .knowledge } label: {
                            rowLabel("资料库", icon: "books.vertical", summary: knowledgeSummary, p)
                        }
                        .buttonStyle(.plain)
                        Button { sheet = .actions } label: {
                            rowLabel("助手动作", icon: "clock.arrow.circlepath", summary: "\(ActionReceiptStore.shared.receipts.count) 条收据 · 可撤销", p)
                        }
                        .buttonStyle(.plain)
                        navRow("定位与城市", icon: "location", summary: placeSummary, p, .place)
                        navRow("分享与剪贴板", icon: "square.and.arrow.up", summary: "分享给鲸 · 剪贴板链接胶囊", p, .share)
                        navRow("备份与隐私", icon: "lock.shield", summary: "备份/恢复 · 诊断日志 · 通知", p, .backup)
                        navRow("离线缓存", icon: "internaldrive", summary: "探索与榜单离线缓存", p, .offline)
                    }
                    group("版本", p) {
                        navRow("关于", icon: "info.circle", summary: "鲸 \(Self.appVersion)", p, .about)
                    }
                }
                .padding(.horizontal, MistMetric.hPadding)
                .padding(.top, 2)
                .padding(.bottom, 6)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(MistBackdrop(style: .soft))
            .navigationTitle("设置与说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成", systemImage: "xmark") {
                        if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { saveAssistantKey() }
                        if !tavilyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { saveTavilyKey() }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(restoringBackup || exportingBackup)
                }
            }
            .sheet(item: $sheet) { target in
                switch target {
                case .history:
                    ConversationListView(model: assistant) { id in
                        let group = WorkGroup.collect(tasks: todos.items, entries: diary.entries).first {
                            $0.id == assistant.conversations.current?.workTopicID
                        }
                        let context = group?.askContext(from: "最近对话") ?? .empty
                        dismiss()
                        AppRouter.shared.openAsk(seed: AskSeed(prompt: nil, context: context, conversationID: id))
                    }
                case .voiceHistory: VoiceHistorySheet()
                case .memory: MemoryCenterView(embedded: false)
                case .briefing: BriefingInboxView()
                case .reminders: ProactiveCenterView()
                case .actions: AssistantActionsView()
                case .knowledge: KnowledgeBaseView()
                }
            }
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
                            if !restored.skipped.isEmpty { backupMessage?.append("，另有 \(restored.skipped.count) 项未恢复") }
                            refreshCounts()
                            backupURL = nil
                        } catch { backupMessage = FriendlyError.text(error) }
                    }
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled { backupMessage = FriendlyError.text(error) }
                }
            }
            .task { refreshCounts() }
            .navigationDestination(for: Page.self) { page in
                destination(for: page)
            }
        }
        .interactiveDismissDisabled(restoringBackup || exportingBackup)
        .presentationDragIndicator(.visible)
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    @ViewBuilder
    private func destination(for page: Page) -> some View {
        switch page {
        case .guide(let section): WhaleGuide(section: section)
        case .appearance: appearancePage
        case .services: ServiceStatusPage()
        case .models: modelCloudPage
        case .cloud: CloudBridgeSettingsView()
        case .voice: VoiceSettingsPage()
        case .widgets: widgetsSiriPage
        case .place: PlaceSettingsPage()
        case .share: sharePage
        case .backup: backupPage
        case .offline: offlinePage
        case .about: aboutPage
        }
    }

    private func refreshCounts() {
        memoryCount = MemoryHub.shared.memoryFacts().count
        rulesCount = MemoryHub.shared.rules.count
    }

    private func shortcuts(_ p: MistPalette) -> some View {
        group("", p) {
            navRow("界面总览", icon: "iphone", summary: "", p, .guide(.pages))
            navRow("手势指南", icon: "hand.raised", summary: "", p, .guide(.gestures))
            navRow("体验事项与问鲸", icon: "point.3.connected.trianglepath.dotted", summary: "", p, .guide(.work))
            navRow("切换深浅外观", icon: "moon.fill", summary: "", p, .appearance)
            Button { sheet = .briefing } label: { rowLabel("管理订阅", icon: "slider.horizontal.3", summary: "", p) }
            Button { sheet = .history } label: { rowLabel("最近对话", icon: "clock.arrow.circlepath", summary: "", p) }
            Button { sheet = .voiceHistory } label: { rowLabel("通话记录", icon: "phone", summary: "", p) }
        }.buttonStyle(.plain)
    }

    private func group<Content: View>(_ title: String, _ p: MistPalette, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(.headline).foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content() }.padding(.horizontal, 16).whaleCard()
        }
    }

    private func rowLabel(_ title: String, icon: String, summary: String, _ p: MistPalette) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.medium)).foregroundStyle(Color.accentColor)
                .frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body).foregroundStyle(p.textPrimary)
                if !summary.isEmpty {
                    Text(summary).font(.footnote).foregroundStyle(p.textSecondary).lineLimit(2)
                }
            }.multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, summary.isEmpty ? 5 : 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(uiColor: .separator)).frame(height: 0.5).padding(.leading, 36)
        }
        .contentShape(Rectangle())
    }

    /// 只在进入服务页或从编辑页返回时读一次，视图状态不保存凭据。
    private struct ServiceStatusPage: View {
        private struct Service: Identifiable {
            let id: String
            let configured: Bool
        }
        @State private var services: [Service] = []

        var body: some View {
            List {
                Section {
                    ForEach(services) { item in
                        LabeledContent(item.id) {
                            Label(item.configured ? "已配置" : "待配置", systemImage: item.configured ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.configured ? Color.green : Color.secondary)
                        }
                    }
                } header: {
                    if !services.isEmpty {
                        Text("已配置 \(services.filter { $0.configured }.count) 项，共 \(services.count) 项")
                    }
                } footer: {
                    Text("这里检查本机是否有配置。进入模型或语音设置，可单独测试连接和试听。")
                }
                Section {
                    NavigationLink("模型与联网搜索", value: Page.models)
                    NavigationLink("实时语音与朗读", value: Page.voice)
                }
            }
            .navigationTitle("服务配置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                services = [
                    Service(id: "DeepSeek", configured: AIChatConfig.apiKey(for: .deepseek) != nil),
                    Service(id: "智谱", configured: AIChatConfig.apiKey(for: .zhipu) != nil),
                    Service(id: "Tavily 联网搜索", configured: AssistantViewModel.currentTavilyKey != nil),
                    Service(id: "火山实时语音", configured: VolcanoConfig.isConfigured),
                    Service(id: "讯飞朗读", configured: IFlytekCredentials.load() != nil)
                ]
            }
        }
    }

    private func navRow(_ title: String, icon: String, summary: String, _ p: MistPalette, _ page: Page) -> some View {
        NavigationLink(value: page) {
            rowLabel(title, icon: icon, summary: summary, p)
        }
        .buttonStyle(.plain)
    }

    private var modelSummary: String {
        let config = AIChatConfig.current
        return "\(config.provider.title) · \(config.model)"
    }

    private var reminderSummary: String {
        "闹钟 \(ScheduledTaskStore.shared.tasks.isEmpty ? "0" : "定时任务 \(ScheduledTaskStore.shared.tasks.count)")"
    }

    private var knowledgeSummary: String {
        let stats = KnowledgeLibrary.shared.statistics
        return stats.isEmpty ? "还没有收进资料" : stats.headline
    }

    private var placeSummary: String {
        if settings.useCurrentLocation { return "实时定位" }
        return settings.place.isSet ? settings.place.name : "搜索定位"
    }

    private static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version)（\(build)）"
    }

    // MARK: - 模型与云端

    private var modelCloudPage: some View {
        List {
            assistantSection
            cloudSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("模型与云端")
        .onAppear {
            refreshAssistantKeyState()
            hasTavilyKey = AssistantViewModel.currentTavilyKey != nil
        }
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "清除 \(settings.aiProvider.title) 的 API Key？",
            isPresented: $confirmClearAssistantKey,
            titleVisibility: .visible
        ) {
            Button("清除 Key", role: .destructive) { clearAssistantKey() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除后需要重新填写才能继续用 \(settings.aiProvider.title) 对话；另一家提供商的 Key 不受影响。")
        }
        .confirmationDialog(
            "清除 Tavily Key？",
            isPresented: $confirmClearTavilyKey,
            titleVisibility: .visible
        ) {
            Button("清除 Key", role: .destructive) { clearTavilyKey() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除后联网搜索（web_search）会提示没有配置 Key；国内新闻、热榜等免 Key 的工具不受影响。")
        }
    }

    private var assistantSection: some View {
        Section {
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
                Text(hasAssistantKey ? "已配置" : "未配置").foregroundStyle(Theme.secondaryText)
            }

            HStack(spacing: Space.s) {
                SecureField(hasAssistantKey ? "已保存，可填新的覆盖" : settings.aiProvider.keyPlaceholder, text: $apiKeyDraft)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("保存") { saveAssistantKey() }
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(testingKey ? "测试中" : "测试连接") { Task { await testAssistantKey() } }
                    .disabled(testingKey || (!hasAssistantKey && apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty))
            }
            if let keyTestResult {
                Text(keyTestResult)
                    .font(.gmMeta)
                    .foregroundStyle(keyTestOK ? Theme.accentText : Theme.warning)
            }
            Text("\(settings.aiProvider.title) 的 Key 单独存在本机 Keychain 里，切回另一家不用重填。")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
            if let console = settings.aiProvider.consoleURL {
                Link(destination: console) {
                    Label("去 \(settings.aiProvider.consoleTitle) 控制台获取 API Key", systemImage: "arrow.up.right.square")
                        .font(.gmMeta)
                }
            }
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
                                } else { Text(model) }
                            }
                        }
                    } label: {
                        Text(AIProvider.zhipu.resolveModel(settings.zhipuModel)).foregroundStyle(Theme.accentText)
                    }
                }
                TextField("自定义模型 ID，比如 glm-4-flash-250414", text: settings.binding(\.zhipuModel))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.gmBody)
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
                                } else { Text(model) }
                            }
                        }
                    } label: {
                        Text(AIProvider.deepseek.resolveModel(settings.deepseekModel)).foregroundStyle(Theme.accentText)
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

            // 清除 Key 收在不起眼的位置，并且点了还要二次确认，避免误触
            if hasAssistantKey {
                Button {
                    confirmClearAssistantKey = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                        Text("清除 \(settings.aiProvider.title) 的 Key…")
                    }
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
            }

            DisclosureGroup("联网搜索 Key") {
                HStack(spacing: Space.s) {
                    SecureField(hasTavilyKey ? "已保存，可填新的覆盖" : "tvly-...", text: $tavilyDraft)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("保存") { saveTavilyKey() }
                        .disabled(tavilyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if hasTavilyKey {
                    Button {
                        confirmClearTavilyKey = true
                    } label: {
                        Text("清除 Tavily Key…")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                Text("联网搜索（web_search）用 Tavily，需要单独申请 Key；国内新闻与热榜走公开接口，不需要填这里的 Key。")
                    .font(.gmMeta)
                    .foregroundStyle(.secondary)
            }

            Text("写操作规则：新增类（待办、日记、闹钟、定时任务、记忆、日程）直接执行，并在 4 秒内可撤销；删除类必须二次确认，执行后同样留收据。")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var cloudSection: some View {
        Section("云端引擎") {
            NavigationLink(value: Page.cloud) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("云端引擎")
                    Text(cloudSummary).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    private var cloudSummary: String {
        let config = CloudBridgeConfig.shared
        if config.isReady { return "已配对 · 对话与深度任务可本地/云端切换" }
        if config.isMissingCredentials { return "凭据丢了，需要重新配对" }
        return "未配对 · 可选"
    }

    // MARK: - 小组件与 Siri

    private var widgetsSiriPage: some View {
        List {
            Section("Siri 与快捷指令") {
                Label("问鲸", systemImage: "bubble.left.and.bubble.right.fill")
                Label("记一句", systemImage: "square.and.pencil")
                Label("记日记", systemImage: "book.closed.fill")
                Label("记一条待办", systemImage: "checklist")
            }
            Section("小组件") {
                Text("主屏 / 锁屏小组件展示今日名句、待办数与未读简报，不再依赖「今天一件事」。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("小组件与 Siri")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 分享与剪贴板

    private var sharePage: some View {
        List {
            Section("分享给鲸") {
                Text("在 Safari、相册等系统分享面板中选择「分享给鲸」，内容会出现在鲸的输入栏；也可以选择「存进资料库」直接入库。")
                    .font(.gmBody).foregroundStyle(Theme.secondaryText)
            }
            Section("剪贴板链接") {
                Text("回到鲸时如果剪贴板里有网页链接，会浮出一枚轻胶囊，点一下才读取并把链接带进对话。")
                    .font(.gmBody).foregroundStyle(Theme.secondaryText)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("分享与剪贴板")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 备份与隐私

    private var backupPage: some View {
        List {
            notificationSection
            dataSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("备份与隐私")
        .task(id: scenePhase) {
            if scenePhase == .active { await refreshNotificationStatus() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var notificationSection: some View {
        Section("通知") {
            HStack {
                Text("通知权限")
                Spacer()
                Text(notificationStatusText).font(.gmMeta).foregroundStyle(Theme.secondaryText)
            }
            if notificationStatus == .notDetermined {
                Button("开启通知") {
                    Task {
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                        await Reminders.sync(todos.items)
                        await scheduled.resyncNotifications()
                        await refreshNotificationStatus()
                    }
                }
            } else if notificationStatus == .denied {
                Button("去系统设置开启通知") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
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

    private var dataSection: some View {
        Section("数据与隐私") {
            Button {
                guard !exportingBackup, !restoringBackup else { return }
                exportingBackup = true
                Task {
                    defer { exportingBackup = false }
                    backupURL = await BackupBuilder.makeFile(todos: todos.items, diary: diary.entries)
                    backupMessage = backupURL == nil ? "备份生成失败，稍后再试" : nil
                }
            } label: { Label(exportingBackup ? "正在生成备份…" : "生成备份文件", systemImage: "externaldrive") }
            .disabled(exportingBackup || restoringBackup)

            if let backupURL, !exportingBackup, !restoringBackup {
                ShareLink(item: backupURL) { Label("分享备份文件", systemImage: "square.and.arrow.up") }
            }
            Button {
                backupMessage = nil
                importingBackup = true
            } label: { Label(restoringBackup ? "正在恢复备份…" : "从备份恢复", systemImage: "arrow.down.doc") }
            .disabled(restoringBackup || exportingBackup)
            if let backupMessage {
                Text(backupMessage).font(.gmMeta).foregroundStyle(Theme.secondaryText)
            }
            Button {
                Task { await syncTodosToCalendar() }
            } label: { Label(syncingCalendar ? "正在写入日历…" : "把待办写入系统日历", systemImage: "calendar.badge.plus") }
            .disabled(syncingCalendar)
            if let calendarMessage {
                Text(calendarMessage).font(.gmMeta).foregroundStyle(Theme.secondaryText)
            }
            Text("只写入有截止时间、还没完成的待办；重复待办会写成重复事件。")
                .font(.gmBody).foregroundStyle(Theme.tertiaryText)
            Text("对话使用所选模型服务，联网搜索使用 Tavily（国内新闻与热榜为公开接口，不需要 Key）。根据当前语音服务，朗读或通话可能由讯飞或火山处理。")
                .font(.gmBody).foregroundStyle(Theme.secondaryText)
            DisclosureGroup("诊断日志") {
                if FileManager.default.fileExists(atPath: AppLog.fileURL.path) {
                    ShareLink(item: AppLog.fileURL) { Label("导出诊断日志", systemImage: "square.and.arrow.up") }
                    Button("清空日志", role: .destructive) { AppLog.clear() }
                } else {
                    Text("暂无日志").font(.gmMeta).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    // MARK: - 离线缓存

    private var offlinePage: some View {
        List {
            Section("离线缓存") {
                Text("探索资讯、榜单与天气会缓存最近一次结果；没网时先显示上次内容并标注离线。下拉刷新会更新缓存，「换一批」会切换已加载的推荐。")
                    .font(.gmBody).foregroundStyle(Theme.secondaryText)
                Button("清除离线缓存", role: .destructive) { confirmClearCache = true }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("离线缓存")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除离线缓存？", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("清除", role: .destructive) { FeedCache.clear() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会清掉探索/榜单/天气的离线缓存，不影响待办、日记、对话、资料库与记忆。")
        }
    }

    // MARK: - 外观与关于

    private var appearancePage: some View {
        List {
            Section("外观") {
                Picker("外观", selection: settings.binding(\.appearance)) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var aboutPage: some View {
        List {
            Section("关于") {
                LabeledContent("应用", value: "鲸（GameMate）")
                LabeledContent("版本", value: Self.appVersion)
                LabeledContent("主题", value: "雾光 Mist")
                LabeledContent("对话工具", value: "27 项")
                LabeledContent("快捷指令", value: "4 个")
            }
            Section {
                Text("雾光主题 · 今天 / 探索 / 问鲸 / 行动 / 足迹；音乐、分享、资料库、深度任务与云端引擎均在本机可用时正常运行。")
                    .font(.gmBody).foregroundStyle(Theme.secondaryText)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 动作

    private func refreshAssistantKeyState() {
        // 用 apiKey(for:) 而不是直接读 Keychain：构建期内置的注入 Key 也算已配置
        hasAssistantKey = AIChatConfig.apiKey(for: settings.aiProvider) != nil
    }

    private func saveAssistantKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let provider = settings.aiProvider
        let saved = KeychainStore.save(trimmed, for: provider.keychainKey)
        apiKeyDraft = ""
        if saved { AIChatConfig.inject("", for: provider) }
        refreshAssistantKeyState()
        keyTestOK = saved
        keyTestResult = saved ? "已保存到 \(provider.title) 的独立 Keychain 槽位" : "保存失败，请重试"
        if saved { NotificationCenter.default.post(name: .assistantKeyChanged, object: nil) }
    }

    private func clearAssistantKey() {
        ModelKeySeed.disableDefault(settings.aiProvider.rawValue)
        AIChatConfig.inject("", for: settings.aiProvider)
        KeychainStore.delete(settings.aiProvider.keychainKey)
        hasAssistantKey = false
        apiKeyDraft = ""
        keyTestResult = nil
        NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
    }

    private func saveTavilyKey() {
        let trimmed = tavilyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        hasTavilyKey = KeychainStore.save(trimmed, for: AssistantViewModel.tavilyKeyName)
        if hasTavilyKey {
            AssistantViewModel.resetTavilyOverride()
            tavilyDraft = ""
            NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
        }
    }

    private func clearTavilyKey() {
        ModelKeySeed.disableDefault("tavily")
        AssistantViewModel.resetTavilyOverride()
        KeychainStore.delete(AssistantViewModel.tavilyKeyName)
        hasTavilyKey = false
        tavilyDraft = ""
        NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
    }

    private func testAssistantKey() async {
        let provider = settings.aiProvider
        let typed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = typed.isEmpty ? (AIChatConfig.apiKey(for: provider) ?? "") : typed
        guard !candidate.isEmpty else {
            keyTestOK = false
            keyTestResult = "先填 \(provider.title) API Key 再测试"
            return
        }
        let model = provider == .zhipu ? AIProvider.zhipu.resolveModel(settings.zhipuModel) : AIProvider.deepseek.resolveModel(settings.deepseekModel)
        testingKey = true
        keyTestResult = nil
        do {
            let result = try await DeepSeekService.probe(provider: provider, model: model, apiKey: candidate)
            keyTestOK = true
            keyTestResult = "连接正常 · \(Int((result.latency * 1000).rounded())) ms · \(result.reply)"
        } catch {
            keyTestOK = false
            keyTestResult = DeepSeekService.friendlyMessage(for: error, provider: provider, model: model)
        }
        testingKey = false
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
            } catch { failed += 1 }
        }
        calendarMessage = failed == 0 ? "已写入 \(written) 条待办" : "写入 \(written) 条，失败 \(failed) 条"
    }
}

// MARK: - 语音与朗读

private struct VoiceSettingsPage: View {
    @State private var speaker: SpeechSpeaker?

    @State private var showIFlytek = false
    @State private var iflytekAppID = ""
    @State private var iflytekKeyDraft = ""
    @State private var iflytekSecretDraft = ""
    @State private var iflytekVoice = "x4_yezi"
    @State private var iflytekSaved = false
    @State private var iflytekMessage: String?
    @State private var showVolcano = false
    @State private var volcanoAppID = ""
    @State private var volcanoToken = ""
    @State private var volcanoSaved = false
    @State private var volcanoTesting = false
    @State private var volcanoMessage: String?
    @State private var volcanoTTSTesting = false
    @State private var volcanoTTSMessage: String?

    private func previewSpeaker() -> SpeechSpeaker {
        if let speaker { return speaker }
        let instance = SpeechSpeaker()
        speaker = instance
        return instance
    }

    var body: some View {
        List {
            voiceSection
            volcanoSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("语音与朗读")
        .onDisappear { speaker?.stop() }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var voiceSection: some View {
        Section("朗读") {
            HStack {
                Text("当前提供方")
                Spacer()
                Text(SpeechEnginePlan.current.summary).foregroundStyle(Theme.secondaryText)
            }
            Button("试听") { previewSpeaker().speak("你好，我是鲸。今天也要好好生活。") }
            Button(volcanoTTSTesting ? "测试中…" : "测试火山合成") { Task { await testVolcanoTTS() } }
                .disabled(volcanoTTSTesting || !VolcanoConfig.isConfigured)
            if let volcanoTTSMessage {
                Text(volcanoTTSMessage).font(.gmMeta).foregroundStyle(Theme.accentText)
            }
            LabeledContent("实时通话", value: VolcanoConfig.isConfigured ? "火山 · 已就绪" : "本机识别与朗读")
            DisclosureGroup("自定义讯飞语音", isExpanded: $showIFlytek) {
                fieldRow("APPID", text: $iflytekAppID, secure: false, placeholder: "控制台 APPID")
                fieldRow("APIKey", text: $iflytekKeyDraft, secure: true, placeholder: iflytekSaved ? "已保存" : "32 位字符")
                fieldRow("APISecret", text: $iflytekSecretDraft, secure: true, placeholder: iflytekSaved ? "已保存" : "32 位字符")
                fieldRow("发音人", text: $iflytekVoice, secure: false, placeholder: "x4_yezi")
                HStack(spacing: Space.m) {
                    Button("保存") { saveIFlytek() }
                        .disabled(iflytekAppID.trimmingCharacters(in: .whitespaces).isEmpty)
                    if iflytekSaved { Button("清除", role: .destructive) { clearIFlytek() } }
                    Spacer()
                }
                if let iflytekMessage {
                    Text(iflytekMessage).font(.gmMeta).foregroundStyle(Theme.accentText)
                }
            }
            .onAppear { loadIFlytek() }
        }
    }

    private var volcanoSection: some View {
        Section("火山实时语音") {
            DisclosureGroup(isExpanded: $showVolcano) {
                fieldRow("APP ID", text: $volcanoAppID, secure: false, placeholder: "控制台 APP ID")
                fieldRow("Access Token", text: $volcanoToken, secure: true, placeholder: volcanoSaved ? "已保存" : "控制台 Access Token")
                HStack(spacing: Space.m) {
                    Button("保存") { saveVolcano() }
                    if volcanoSaved { Button("清除", role: .destructive) { clearVolcano() } }
                    Button(volcanoTesting ? "测试中…" : "测试连接") { Task { await testVolcano() } }
                        .disabled(volcanoTesting)
                    Spacer()
                }
                if let volcanoMessage {
                    Text(volcanoMessage).font(.gmMeta).foregroundStyle(Theme.accentText)
                }
                Text("有内置配置时可直接通话。这里可以设置自己的账号。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.tertiaryText)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("火山实时语音")
                    Text(VolcanoConfig.isConfigured ? VolcanoConfig.sourceDescription : "未配置")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .onAppear { loadVolcano() }
        }
    }

    private func fieldRow(_ label: String, text: Binding<String>, secure: Bool, placeholder: String) -> some View {
        HStack(spacing: Space.s) {
            Text(label)
            Spacer(minLength: Space.s)
            Group {
                if secure { SecureField(placeholder, text: text) } else { TextField(placeholder, text: text) }
            }
            .multilineTextAlignment(.trailing)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        }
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
        if !key.isEmpty { KeychainStore.save(key, for: "iflytek.apikey"); iflytekKeyDraft = "" }
        let secret = iflytekSecretDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty { KeychainStore.save(secret, for: "iflytek.apisecret"); iflytekSecretDraft = "" }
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
        volcanoMessage = saved ? "已保存，语音通话会优先用火山实时语音" : "保存失败，可能是 Keychain 不可用；可以用构建注入"
    }

    private func clearVolcano() {
        VolcanoConfig.clear()
        volcanoToken = ""
        volcanoMessage = VolcanoConfig.isConfigured ? "已清除手动填写，当前改用 App 内置凭证" : "已清除，语音通话回到原来的识别 + 朗读"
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
        volcanoMessage = await VolcanoRealtimeService.testConnection(appID: appID, accessToken: accessToken)
    }

    private func testVolcanoTTS() async {
        guard let appID = VolcanoConfig.appID, let accessToken = VolcanoConfig.accessToken else {
            volcanoTTSMessage = "还没有配置火山 APP ID / Access Token"
            return
        }
        volcanoTTSTesting = true
        defer { volcanoTTSTesting = false }
        let result = await VolcanoTTS.probe(appID: appID, accessToken: accessToken)
        volcanoTTSMessage = result.message
        if let audio = result.audio { previewSpeaker().playPreview(audio) }
    }
}

// MARK: - 定位与城市

private struct PlaceSettingsPage: View {
    @Environment(SettingsStore.self) private var settings
    @StateObject private var location = LocationProvider()
    @State private var cityRequest = 0
    @State private var results: [GeocodeSuggestion] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var query = ""

    var body: some View {
        List {
            Section {
                Picker("定位方式", selection: locationModeBinding) {
                    Text("实时定位").tag(true)
                    Text("搜索定位").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if settings.useCurrentLocation {
                    HStack { Text("定位权限"); Spacer(); Text(locationStatusText).font(.gmMeta).foregroundStyle(Theme.secondaryText) }
                    HStack { Text("当前位置"); Spacer(); Text(location.location == nil ? "获取中…" : "已获取").font(.gmMeta).foregroundStyle(Theme.secondaryText) }
                    if let error = location.errorMessage {
                        Text(error).font(.gmMeta).foregroundStyle(Theme.warning)
                    }
                    if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                        Button("去系统设置开启定位") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    } else if location.authorizationStatus == .notDetermined {
                        Button("请求定位授权") { location.request() }
                    }
                    Text("使用设备实时定位；未授权时会退回搜索定位里选择的城市。")
                        .font(.gmBody).foregroundStyle(Theme.tertiaryText)
                } else {
                    HStack(spacing: Space.s) {
                        TextField("搜索城市，如 上海 / Tokyo", text: $query)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await searchCity() } }
                        Button("搜索") { Task { await searchCity() } }
                    }
                    if searching {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("搜索中…").font(.gmMeta).foregroundStyle(Theme.secondaryText) }
                    }
                    if let searchError {
                        Text(searchError).font(.gmMeta).foregroundStyle(Theme.warning)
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
                                        Text(hit.subtitle).font(.gmMeta).foregroundStyle(Theme.secondaryText)
                                    }
                                }
                                Spacer()
                                if hit.place == settings.place {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accentText)
                                }
                            }
                        }
                    }
                    HStack { Text("当前城市"); Spacer(); Text(settings.place.isSet ? settings.place.name : "未选择").font(.gmMeta).foregroundStyle(Theme.secondaryText) }
                    Text("搜索城市后，天气和附近地点都会使用这个位置。")
                        .font(.gmBody).foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(MistBackdrop(style: .soft))
        .navigationTitle("定位与城市")
        .navigationBarTitleDisplayMode(.inline)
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
