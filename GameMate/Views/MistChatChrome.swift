import SwiftUI

/// 顶栏「模型与执行位置」合并胶囊打开的设置面板。
struct MistEngineSheet: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var cloudConfig = CloudBridgeConfig.shared

    @State private var provider: AIProvider = AIChatConfig.current.provider
    @State private var modelID: String = AIChatConfig.current.model
    @State private var useCloud: Bool = false
    @State private var didLoad = false

    private var modelOptions: [String] {
        provider.presetModels
    }

    var body: some View {
        let p = Mist.palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("对话模型").font(MistType.cardTitleCompact).foregroundStyle(p.textPrimary)
                        Picker("模型提供商", selection: $provider) {
                            ForEach(AIProvider.allCases) { item in
                                Text(item.segmentTitle).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: provider) { _, newProvider in
                            modelID = newProvider.resolveModel(
                                newProvider == .zhipu ? settings.zhipuModel : settings.deepseekModel
                            )
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(modelOptions, id: \.self) { model in
                                    let selected = modelID == model
                                    Button {
                                        modelID = model
                                    } label: {
                                        Text(model)
                                            .font(MistType.compactControl.weight(selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? p.selectedText : p.textSecondary)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 38)
                                            .background(Capsule().fill(selected ? p.selectedPill : p.panel.opacity(0.75)))
                                            .overlay(Capsule().strokeBorder(p.rim.opacity(0.6), lineWidth: 0.75))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                                }
                            }
                        }
                        TextField("自定义模型 ID", text: $modelID)
                            .font(MistType.body)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.input))
                        Text("已配置模型：\(provider.title) 的 Key 存在本机 Keychain；自定义 ID 直接作为请求 model。")
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                    }
                    .padding(16)
                    .mistPanel(cornerRadius: MistMetric.cardRadius)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("执行位置").font(MistType.cardTitleCompact).foregroundStyle(p.textPrimary)
                        if cloudConfig.isReady {
                            Picker("执行位置", selection: $useCloud) {
                                Text("本地").tag(false)
                                Text("云端").tag(true)
                            }
                            .pickerStyle(.segmented)
                            Text("云端已配对：\(cloudConfig.endpointText)。离线时自动回退本地并显示实际执行位置。")
                                .font(MistType.meta)
                                .foregroundStyle(p.textSecondary)
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: "iphone").foregroundStyle(p.accent)
                                Text("当前实际执行位置：本地（云端未配对，可在设置 › 模型与云端 › 云端引擎配置）")
                                    .font(MistType.body)
                                    .foregroundStyle(p.textSecondary)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mistPanel(cornerRadius: MistMetric.cardRadius)
                }
                .padding(.horizontal, MistMetric.hPadding)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(MistBackdrop(style: .soft))
            .navigationTitle("模型与执行位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { apply() }.fontWeight(.semibold)
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        provider = settings.aiProvider
        modelID = AIChatConfig.current.model
        useCloud = cloudConfig.isReady && cloudConfig.preferCloudForChat
    }

    private func apply() {
        settings.aiProvider = provider
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = provider.resolveModel(trimmed)
        if provider == .zhipu {
            settings.zhipuModel = resolved
        } else {
            settings.deepseekModel = resolved
        }
        settings.save()
        if cloudConfig.isReady {
            cloudConfig.setPreferCloudForChat(useCloud)
        }
        NotificationCenter.default.post(name: .assistantKeyChanged, object: nil)
        Haptics.selection()
        dismiss()
    }
}

/// 鲸页顶栏「···」面板：历史会话 / 新对话 / 资料库 / 对话模型与执行位置。
/// 只移动入口，不改变这些能力本身。
struct MistMoreSheet: View {
    let canStartNewConversation: Bool
    var modelSummary: String? = nil
    let onHistory: () -> Void
    let onNewConversation: () -> Void
    let onKnowledge: () -> Void
    let onEngine: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Mist.palette(scheme)
        NavigationStack {
            VStack(spacing: 0) {
                moreRow("历史会话", icon: "clock.arrow.circlepath", color: Mist.hex(0x0B6FA8), p, action: onHistory)
                divider(p)
                moreRow("新对话", icon: "square.and.pencil", color: Mist.hex(0x1F7A64), p, action: onNewConversation)
                    .disabled(!canStartNewConversation)
                    .opacity(canStartNewConversation ? 1 : 0.45)
                divider(p)
                moreRow("资料库", icon: "books.vertical", color: Mist.hex(0x8A5A12), p, action: onKnowledge)
                divider(p)
                moreRow("对话模型与执行位置", icon: "cpu", color: Mist.hex(0x4B5563), p, subtitle: modelSummary, action: onEngine)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(MistBackdrop(style: .soft).ignoresSafeArea())
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle("对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(372)])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func divider(_ p: MistPalette) -> some View {
        Rectangle().fill(p.line).frame(height: 1).padding(.leading, 52)
    }

    private func moreRow(
        _ title: String,
        icon: String,
        color: Color,
        _ p: MistPalette,
        subtitle: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(color)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(MistType.cardTitleCompact).foregroundStyle(p.textPrimary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(MistType.meta).foregroundStyle(p.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.textSecondary.opacity(0.7))
            }
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(subtitle == nil ? title : "\(title)，\(subtitle ?? "")")
    }
}

/// 输入栏「＋」面板：严格四项：相册、拍照、文件、深度研究。
struct MistAddPanel: View {
    let onAlbum: () -> Void
    let onCamera: () -> Void
    let onFiles: () -> Void
    let onDeepTask: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var deepTasks = DeepTaskCenter.shared

    private var deepTaskSubtitle: String {
        guard let active = deepTasks.active else { return "编辑计划与生成报告" }
        switch active.status {
        case .completed: return "报告已完成"
        case .paused: return "已暂停 · 继续执行"
        case .planning, .awaitingApproval: return "待确认计划"
        default: return "执行中 · 点开继续查看"
        }
    }

    var body: some View {
        let p = Mist.palette(scheme)
        NavigationStack {
            VStack(spacing: 0) {
                row("相册", icon: "photo.on.rectangle", color: Mist.hex(0x15836C), p, action: onAlbum)
                divider(p)
                row("拍照", icon: "camera", color: Mist.hex(0x5B6A7C), p, action: onCamera)
                divider(p)
                row("文件", icon: "folder", color: Mist.hex(0x398971), p, action: onFiles)
                divider(p)
                row("深度研究", icon: "point.3.connected.trianglepath.dotted", color: Mist.hex(0x7451BA), p, subtitle: deepTaskSubtitle, action: onDeepTask)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(MistBackdrop(style: .soft).ignoresSafeArea())
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle("添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(356)])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func divider(_ p: MistPalette) -> some View {
        Rectangle().fill(p.line).frame(height: 1).padding(.leading, 52)
    }

    private func row(_ title: String, icon: String, color: Color, _ p: MistPalette, subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(color)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(MistType.cardTitleCompact).foregroundStyle(p.textPrimary)
                    if let subtitle {
                        Text(subtitle).font(MistType.meta).foregroundStyle(p.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.textSecondary.opacity(0.7))
            }
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(subtitle == nil ? title : "\(title)，\(subtitle ?? "")")
    }
}
