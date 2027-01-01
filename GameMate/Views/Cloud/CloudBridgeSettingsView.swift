import SwiftUI
import UIKit

/// 「云端引擎（腾讯云 Hermes）」设置页。
///
/// 这一页只做四件事：配对、测试、开关、备份恢复。
/// 所有敏感字段（Bearer Token / 证书指纹）走 `CloudBridgeConfig` 的 Keychain 通道，
/// 页面上只显示指纹头尾各 8 位用于「是不是同一张证书」的肉眼核对。
struct CloudBridgeSettingsView: View {
    @State private var config = CloudBridgeConfig.shared
    @State private var briefingSync = CloudBriefingSync.shared
    @State private var backup = CloudBackupService.shared
    @State private var cloudTasks = CloudDeepTaskCenter.shared

    @State private var showManualEditor = false
    @State private var manualHost = ""
    @State private var manualPort = String(CloudBridgeConfig.defaultPort)
    @State private var manualToken = ""
    @State private var manualFingerprint = ""

    @State private var isTesting = false
    @State private var isBackingUp = false
    @State private var isRestoring = false
    @State private var probe: CloudHealthProbe?
    @State private var notice: String?
    @State private var noticeIsError = false

    @State private var showRestoreConfirm = false
    @State private var showDisconnectConfirm = false

    var body: some View {
        List {
            statusSection
            pairingSection
            switchSection
            backupSection
            dangerSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("云端引擎")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            prefillManualEditor()
            // 已配对的话进来先探一次，用户不用自己点「测试连接」
            if config.isReady, probe == nil { await testConnection() }
        }
        .confirmationDialog(
            "从云端恢复会把内容合并进本机，不会覆盖现有数据。继续吗？",
            isPresented: $showRestoreConfirm,
            titleVisibility: .visible
        ) {
            Button("从云端恢复") {
                Task { await restoreFromCloud() }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            "断开后这台设备不再连云端，本地能力全部保留。继续吗？",
            isPresented: $showDisconnectConfirm,
            titleVisibility: .visible
        ) {
            Button("断开并清除凭据", role: .destructive) { disconnect() }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - 状态

    private var statusSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    CloudStatusDot(isReady: config.isReady)
                    Text(statusTitle)
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    if let probe {
                        Text(probe.latencyText)
                            .font(.gmNumeric(13, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                    }
                }

                Text(statusDetail)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if config.isReady {
                    HStack(spacing: Space.m) {
                        labelPill(systemName: "network", text: config.endpointText)
                        labelPill(systemName: "checkmark.shield", text: config.shortFingerprint)
                    }
                }
            }
            .padding(.vertical, 2)

            if let probe {
                HStack(spacing: Space.s) {
                    Image(systemName: "server.rack")
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                    Text(probe.health.summaryLine)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
            }

            Button {
                Task { await testConnection() }
            } label: {
                HStack(spacing: Space.s) {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "bolt.horizontal")
                            .font(.gmIcon(13, weight: .semibold))
                    }
                    Text(isTesting ? "正在连云端…" : "测试连接")
                        .font(.gmControl.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isTesting || !config.isReady)
            .opacity(config.isReady ? 1 : 0.45)
            .accessibilityLabel("测试云端连接")

            if let notice {
                Text(notice)
                    .font(.gmMeta)
                    .foregroundStyle(noticeIsError ? Theme.warning : Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("连接状态")
        } footer: {
            Text("只有配对成功之后，对话顶栏和深度任务里才会出现「本地 / 云端」切换。没配对时它们完全不出现。")
        }
    }

    // MARK: - 配对

    private var pairingSection: some View {
        Section {
            Button {
                pairFromClipboard()
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.gmIcon(13, weight: .semibold))
                    Text("粘贴配置串配对")
                        .font(.gmControl.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.gmIcon(11, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("从剪贴板读取云端配置串并配对")

            DisclosureGroup(isExpanded: $showManualEditor) {
                TextField("服务器 IP 或域名", text: $manualHost)
                    .font(.gmBody)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .frame(minHeight: 44)

                TextField("端口（默认 8443）", text: $manualPort)
                    .font(.gmBody)
                    .keyboardType(.numberPad)
                    .frame(minHeight: 44)

                SecureField("Bearer Token", text: $manualToken)
                    .font(.gmBody)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)

                TextField("证书指纹（64 位 hex，可带冒号）", text: $manualFingerprint)
                    .font(.gmMono(12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)

                Button {
                    applyManualPairing()
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "checkmark.seal")
                            .font(.gmIcon(13, weight: .semibold))
                        Text("保存并配对")
                            .font(.gmControl.weight(.semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("保存手动填写的配对信息")
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "square.and.pencil")
                        .font(.gmIcon(13, weight: .semibold))
                    Text("手动填写")
                        .font(.gmControl.weight(.semibold))
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        } header: {
            Text("配对")
        } footer: {
            Text("在腾讯云轻量终端跑完 install.sh 后，复制终端最后那行 gamemate-cloud://pair?… 直接粘贴即可。凭据只存进钥匙串，不落明文。")
        }
    }

    // MARK: - 开关

    private var switchSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { config.preferCloudForDeepTasks },
                set: { config.setPreferCloudForDeepTasks($0) }
            )) {
                Label("深度任务优先走云端", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.gmBody)
            }
            .tint(Theme.accent)
            .disabled(!config.isReady)
            .frame(minHeight: 44)

            Toggle(isOn: Binding(
                get: { config.autoSyncBriefings },
                set: { config.setAutoSyncBriefings($0) }
            )) {
                Label("自动同步云端简报", systemImage: "tray.and.arrow.down")
                    .font(.gmBody)
            }
            .tint(Theme.accent)
            .disabled(!config.isReady)
            .frame(minHeight: 44)

            Button {
                Task { await syncBriefingsNow() }
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.gmIcon(13, weight: .semibold))
                    Text("立即同步云端简报")
                        .font(.gmControl.weight(.semibold))
                    Spacer(minLength: 0)
                    if briefingSync.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!config.isReady || briefingSync.isSyncing)
            .opacity(config.isReady ? 1 : 0.45)
        } header: {
            Text("双引擎偏好")
        } footer: {
            Text("深度任务选云端后，提交完可以直接关掉 App，云端跑完再回来接着看。云端不可用时会提供一键回退本地执行。")
        }
    }

    // MARK: - 备份

    private var backupSection: some View {
        Section {
            Button {
                Task { await uploadBackup() }
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "icloud.and.arrow.up")
                        .font(.gmIcon(13, weight: .semibold))
                    Text("立即云端备份")
                        .font(.gmControl.weight(.semibold))
                    Spacer(minLength: 0)
                    if isBackingUp {
                        ProgressView().controlSize(.small)
                    } else if let receipt = backup.lastReceipt {
                        Text("\(receipt.size) 字节")
                            .font(.gmNumeric(11))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!config.isReady || isBackingUp)
            .opacity(config.isReady ? 1 : 0.45)

            Button {
                showRestoreConfirm = true
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.gmIcon(13, weight: .semibold))
                    Text("从云端恢复")
                        .font(.gmControl.weight(.semibold))
                    Spacer(minLength: 0)
                    if isRestoring {
                        ProgressView().controlSize(.small)
                    }
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!config.isReady || isRestoring)
            .opacity(config.isReady ? 1 : 0.45)
            .accessibilityHint("会先验证备份校验和，再只增不减地合并")

            if let lastBackupAt = config.lastBackupAt {
                metaRow("上次云端备份", value: Format.zhDay(lastBackupAt) + " " + Format.zhTime(lastBackupAt))
            }
            if let outcome = backup.lastRestoreOutcome {
                Text(outcome.summaryText)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("跨重装备份")
        } footer: {
            Text("打包规则、自定义技能、未闭环、简报主题与资料库文档元数据；带 SHA-256 摘要，恢复前先校验，恢复时只增不减。资料库正文（可能几百 MB）不进云备份。")
        }
    }

    // MARK: - 危险区

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) {
                showDisconnectConfirm = true
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "link.badge.plus")
                        .font(.gmIcon(13, weight: .semibold))
                        .rotationEffect(.degrees(45))
                    Text("断开并清除凭据")
                        .font(.gmControl.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.destructiveText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!config.enabled)
            .opacity(config.enabled ? 1 : 0.45)

            if !cloudTasks.pendingTracks.isEmpty {
                metaRow("云端待完成", value: "\(cloudTasks.pendingTracks.count) 个任务")
            }
        } header: {
            Text("安全")
        } footer: {
            Text("断开后钥匙串里的 Bearer Token 与证书指纹会被清掉，本机数据一条不动。重新连云端只需要再粘一次配置串。")
        }
    }

    // MARK: - 小零件

    private func labelPill(systemName: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemName)
                .font(.gmIcon(9, weight: .semibold))
            Text(text)
                .font(.gmNumeric(11))
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule(style: .continuous).fill(GlassSoft.glassFill))
    }

    private func metaRow(_ title: String, value: String) -> some View {
        HStack(spacing: Space.s) {
            Text(title)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(.gmNumeric(12))
                .foregroundStyle(Theme.tertiaryText)
        }
        .frame(minHeight: 44)
    }

    // MARK: - 状态文案

    private var statusTitle: String {
        if config.isReady { return "已连接云端引擎" }
        if config.isMissingCredentials { return "凭据丢了，需要重新配对" }
        return "还没配对"
    }

    private var statusDetail: String {
        if config.isReady {
            if let probe {
                return probe.statusTitle + " · " + probe.health.summaryLine
            }
            if let last = config.lastConnectedAt {
                return "上次连上：" + Format.zhDay(last) + " " + Format.zhTime(last)
            }
            return "凭据已就位，点下面的「测试连接」看一眼延迟。"
        }
        if config.isMissingCredentials {
            return "配对信息还在，但钥匙串里的凭据读不出来了。重新粘贴一次配置串即可。"
        }
        return "配对之后，这台 iPhone 就能用腾讯云上的 Hermes Agent 跑重活；不配对也完全不影响本机能力。"
    }

    // MARK: - 动作

    private func prefillManualEditor() {
        manualHost = config.host
        manualPort = String(config.port)
        manualToken = ""
        if let credentials = config.loadCredentials() {
            manualFingerprint = credentials.certificateSHA256
        }
    }

    private func pairFromClipboard() {
        let raw = UIPasteboard.general.string ?? ""
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setNotice("剪贴板里没有内容。先在腾讯云终端复制那行配置串。", isError: true)
            return
        }
        guard let link = CloudPairingParser.extractPairingLink(from: raw) else {
            setNotice(CloudPairingError.notAPairingLink.userMessage, isError: true)
            return
        }
        apply(pairingLink: link)
    }

    private func applyManualPairing() {
        guard let port = Int(manualPort.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            setNotice(CloudPairingError.invalidPort.userMessage, isError: true)
            return
        }
        var components = URLComponents()
        components.scheme = CloudPairingParser.scheme
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "v", value: String(CloudPairingParser.pairingVersion)),
            URLQueryItem(name: "host", value: manualHost.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "token", value: manualToken.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "sha256", value: manualFingerprint.trimmingCharacters(in: .whitespacesAndNewlines))
        ]
        guard let link = components.string else {
            setNotice(CloudPairingError.notAPairingLink.userMessage, isError: true)
            return
        }
        apply(pairingLink: link)
    }

    private func apply(pairingLink: String) {
        switch CloudPairingParser.parse(pairingLink) {
        case .success(let pairing):
            guard config.apply(pairing) else {
                setNotice("凭据没能存进钥匙串，稍后再试一次。", isError: true)
                return
            }
            manualToken = ""
            manualHost = pairing.host
            manualPort = String(pairing.port)
            manualFingerprint = pairing.certificateSHA256
            setNotice("配对成功：\(pairing.endpointText)，正在测试连接…", isError: false)
            Task { await testConnection() }
        case .failure(let error):
            setNotice(error.userMessage, isError: true)
        }
    }

    private func testConnection() async {
        guard let endpoint = config.endpoint else {
            setNotice(CloudBridgeError.notConfigured.userFacingMessage.text, isError: true)
            return
        }
        isTesting = true
        defer { isTesting = false }

        let client = CloudBridgeClient(endpoint: endpoint)
        do {
            let result = try await client.probeHealth()
            probe = result
            config.markConnected()
            setNotice("连接正常 · \(result.latencyText)", isError: false)
            await briefingSync.syncIfNeeded(force: true)
        } catch {
            probe = nil
            let cloudError = (error as? CloudBridgeError) ?? .malformedReply
            setNotice(cloudError.userFacingMessage.text, isError: true)
        }
    }

    private func syncBriefingsNow() async {
        let result = await briefingSync.syncIfNeeded(force: true)
        setNotice(result.message, isError: result.isDegraded)
    }

    private func uploadBackup() async {
        isBackingUp = true
        defer { isBackingUp = false }
        if let receipt = await backup.upload() {
            setNotice("云端备份完成 · \(receipt.size) 字节", isError: false)
        } else {
            setNotice(backup.lastError ?? "这次备份没成，稍后再试。", isError: true)
        }
    }

    private func restoreFromCloud() async {
        isRestoring = true
        defer { isRestoring = false }
        if let outcome = await backup.restoreLatest() {
            setNotice(outcome.summaryText, isError: false)
        } else {
            setNotice(backup.lastError ?? "云端还没有可恢复的备份。", isError: true)
        }
    }

    private func disconnect() {
        cloudTasks.stopPolling()
        cloudTasks.dismissActive()
        config.disconnect()
        probe = nil
        setNotice("已断开，本机数据一条没动。", isError: false)
    }

    private func setNotice(_ text: String, isError: Bool) {
        notice = text
        noticeIsError = isError
    }
}