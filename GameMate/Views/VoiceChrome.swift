import SwiftUI

struct VoicePalette {
    let isDark: Bool
    init(_ scheme: ColorScheme) { isDark = scheme == .dark }
    var primary: Color { .primary }
    var secondary: Color { isDark ? Color(red: 0.72, green: 0.76, blue: 0.88) : Color(red: 0.32, green: 0.37, blue: 0.47) }
    var faint: Color { secondary.opacity(0.86) }
    var glass: Color { isDark ? Color(red: 0.15, green: 0.17, blue: 0.24) : .white.opacity(0.82) }
    var stroke: Color { .white.opacity(isDark ? 0.12 : 0.68) }
}

struct VoiceAuraBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark
                ? [Color(red: 0.06, green: 0.08, blue: 0.14), Color(red: 0.04, green: 0.04, blue: 0.07)]
                : [Color(red: 0.96, green: 0.98, blue: 1), Color(red: 0.95, green: 0.96, blue: 0.99)],
                startPoint: .top, endPoint: .bottom)
            GeometryReader { proxy in
                RadialGradient(colors: [Color.cyan.opacity(dark ? 0.23 : 0.16), .clear],
                               center: UnitPoint(x: 0.09, y: 0.46), startRadius: 0, endRadius: proxy.size.width * 0.78)
                RadialGradient(colors: [Color.indigo.opacity(dark ? 0.28 : 0.14), .clear],
                               center: UnitPoint(x: 0.90, y: 0.46), startRadius: 0, endRadius: proxy.size.width * 0.74)
            }
        }.ignoresSafeArea()
    }
}

struct VoiceTopBar: View {
    let title: String
    let subtitle: String
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VoicePalette(scheme)
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.gmPageTitle)
                    .foregroundStyle(palette.primary)
                Text(subtitle)
                    .font(.gmCompactControl)
                    .foregroundStyle(palette.secondary)
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.gmIcon(15, weight: .semibold))
                    .foregroundStyle(palette.primary.opacity(0.8))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(palette.glass))
                    .overlay(Circle().strokeBorder(palette.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起并结束")
        }
    }
}

struct VoiceCircleControl: View {
    let icon: String
    let title: String
    var size: CGFloat = 54
    var fill: Color?
    var iconColor: Color?
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VoicePalette(scheme)
        VStack(spacing: 10) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: size > 58 ? 23 : 20, weight: .medium))
                    .foregroundStyle(iconColor ?? palette.primary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(fill ?? palette.glass))
                    .shadow(color: .black.opacity(0.075), radius: 12, y: 4)
                    .overlay(
                        Circle().strokeBorder(
                            fill == nil ? palette.stroke : .clear,
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.primary)
        }
    }
}
struct VoiceElapsed: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { tick in
            Text(VoiceCallRecord.clock(tick.date.timeIntervalSince(startedAt)))
                .monospacedDigit()
        }
    }
}

struct VoiceReturnBar: View {
    let work: VoiceCallWork
    var body: some View {
        Button { AppRouter.shared.requestCall() } label: {
            HStack(spacing: 9) {
                Image(systemName: "waveform")
                Text("通话进行中")
                VoiceElapsed(startedAt: work.startedAt)
                Spacer()
                Text("返回通话")
                Image(systemName: "chevron.up")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18).frame(minHeight: 44)
            .background(Color(red: 0, green: 0.47, blue: 0.27), in: Capsule())
        }
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 4)
    }
}

struct VoiceInlineCallCard: View {
    @State private var router = AppRouter.shared
    var body: some View {
        if let call = router.voiceSession, call.isMinimized {
            Button { router.requestCall() } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("通话进行中", systemImage: "waveform")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.foregroundStyle(.blue)
                    if call.showCaptions, let last = call.lines.last {
                        Text(last.question).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        if !last.reply.isEmpty { Text(last.reply).lineLimit(3) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain)
        }
    }
}

struct VoiceStage<Extra: View>: View {
    let work: VoiceCallWork
    let state: String
    let level: Double
    let active: Bool
    let speaking: Bool
    let bands: [Double]
    let muted: Bool
    let aloud: Bool
    let user: String
    let reply: String
    let onWave: () -> Void
    let onMute: () -> Void
    let onSound: () -> Void
    let onEnd: () -> Void
    @ViewBuilder let extra: () -> Extra

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicSize
    @Environment(AssistantViewModel.self) private var model
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var topicOpen: WorkTopic?
    @State private var dragOffset: CGFloat = 0

    private var palette: VoicePalette { VoicePalette(scheme) }
    private var hint: String { muted ? "麦克风已静音" : (speaking ? "轻点波形，打断回答" : "轻点波形，与鲸对话") }

    var body: some View {
        GeometryReader { proxy in
            let short = proxy.size.height < 650
            VStack(spacing: 0) {
                top
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: short ? 8 : 26)
                        Text(state)
                            .font(.largeTitle.bold()).multilineTextAlignment(.center)
                            .minimumScaleFactor(0.8).padding(.horizontal)
                        subject
                        wave.frame(height: max(125, min(proxy.size.height * 0.335, 310)))
                        Text(hint).font(.footnote.weight(.medium)).foregroundStyle(palette.secondary)
                        Spacer(minLength: short ? 12 : 26)
                        if work.showCaptions {
                            VStack(spacing: 12) {
                                if !user.isEmpty {
                                    Text(user).font(.body).foregroundStyle(palette.secondary).lineLimit(3)
                                }
                                if !reply.isEmpty {
                                    Text(reply).font(.title3.weight(.semibold)).lineSpacing(4)
                                }
                            }
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 26)
                        }
                        extra().padding(.horizontal, 20).padding(.top, 10)
                        if let pending = model.pendingAction { confirmation(pending) }
                        Spacer(minLength: 12)
                    }
                    .frame(minHeight: max(0, proxy.size.height - (short ? 180 : 202)))
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                HStack(alignment: .top, spacing: 0) {
                    VoiceCircleControl(icon: muted ? "mic.slash.fill" : "mic", title: muted ? "取消静音" : "静音",
                                       size: short ? 56 : 66, fill: muted ? .blue : nil, iconColor: muted ? .white : nil,
                                       action: onMute).frame(maxWidth: .infinity)
                    VoiceCircleControl(icon: aloud ? "speaker.wave.2" : "speaker.slash", title: aloud ? "关闭朗读" : "朗读",
                                       size: short ? 56 : 66, action: onSound).frame(maxWidth: .infinity)
                    VoiceCircleControl(icon: "phone.down.fill", title: "挂断", size: short ? 56 : 66,
                                       fill: .red, iconColor: .white, action: onEnd).frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 410).padding(.horizontal, 23).padding(.bottom, short ? 8 : 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(VoiceAuraBackground())
        .offset(y: dragOffset)
        .sheet(item: $topicOpen) { WorkDetailView(topic: $0) }
        .onChange(of: model.pendingAction != nil) { _, pending in
            if pending { work.isMinimized = false }
        }
    }

    private var top: some View {
        HStack {
            Button { minimize() } label: { tool("chevron.down") }.accessibilityLabel("收起通话")
            Spacer()
            VStack(spacing: 3) {
                Text("实时对话").font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(active ? Color.green : .orange).frame(width: 7, height: 7)
                    VoiceElapsed(startedAt: work.startedAt)
                        .font(.footnote.weight(.medium)).foregroundStyle(palette.secondary)
                }
            }
            Spacer()
            Menu {
                Button(work.showCaptions ? "关闭字幕" : "显示字幕", systemImage: "captions.bubble") {
                    work.showCaptions.toggle()
                }
                Button("切换到文字对话", systemImage: "bubble.left.and.bubble.right") { chat() }
                Button("结束并整理", systemImage: "phone.down", role: .destructive, action: onEnd)
            } label: { tool("ellipsis") }.accessibilityLabel("通话选项")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { drag in dragOffset = min(115, max(0, drag.translation.height)) }
            .onEnded { drag in
                withAnimation(.easeOut(duration: 0.17)) { dragOffset = 0 }
                if drag.translation.height > 70 || drag.predictedEndTranslation.height > 175 { minimize() }
            })
    }

    private func tool(_ image: String) -> some View {
        Image(systemName: image).font(.body.weight(.semibold)).foregroundStyle(palette.primary)
            .frame(width: 44, height: 44).background(palette.glass, in: Circle())
            .overlay(Circle().stroke(palette.stroke)).shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }

    private var subject: some View {
        Button {
            if let topic = work.context.workTopic { topicOpen = topic } else { chat() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: work.context.workTopic == nil ? "bubble.left.and.bubble.right" : "folder")
                Text(work.context.workTopic?.title ?? work.context.itemTitle ?? "问鲸").lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2)
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
            .frame(minHeight: 44).padding(.horizontal)
        }
    }

    private var wave: some View {
        Button(action: onWave) {
            LiveAudioWaveformView(level: level, isActive: active && !work.isMinimized,
                                  isSpeaking: speaking && !work.isMinimized, bands: bands, muted: muted)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(hint)
    }

    private func confirmation(_ pending: AssistantViewModel.PendingAction) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pending.destructive ? (pending.step == 2 ? "最后确认" : "删除确认") : "需要确认").font(.headline)
            Text(pending.prompt)
            HStack {
                Button("取消") { model.confirmPendingAction(false) }
                Spacer()
                Button(pending.destructive ? (pending.step == 2 ? "确认删除" : "继续") : "允许") {
                    model.confirmPendingAction(true)
                }.buttonStyle(.borderedProminent).tint(pending.destructive ? .red : .blue)
            }
        }
        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 18)
    }

    private func minimize() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        work.isMinimized = true
    }

    private func chat() {
        minimize()
        if let topic = work.context.workTopic,
           let group = WorkGroup.collect(tasks: todos.items, entries: diary.entries).first(where: { $0.id == topic.id }) {
            AppRouter.shared.openAsk(seed: askAboutWork(group))
        } else { AppRouter.shared.openAsk(context: work.context) }
    }
}
