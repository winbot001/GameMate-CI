import SwiftUI
import Foundation

/// 全屏黑胶唱片页：复用 AudioPlayerService 共享状态；横屏左唱片、右信息与控制。
struct MistDeckView: View {
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var showLibrary = false
    @State private var playStartedAt = Date()
    @State private var angleAtPause: Double = 0

    private var hasTrack: Bool { player.source != .none }

    var body: some View {
        ZStack {
            MistBackdrop(style: .deck, alwaysDark: true)
            LinearGradient(
                stops: [
                    .init(color: Mist.hex(0x101D2B, alpha: Mist.alphaByte(0x72)), location: 0),
                    .init(color: Mist.hex(0x1A2B42, alpha: Mist.alphaByte(0x70)), location: 0.30),
                    .init(color: Mist.hex(0x081425, alpha: Mist.alphaByte(0xBC)), location: 0.76),
                    .init(color: Mist.hex(0x0A1422, alpha: Mist.alphaByte(0xD9)), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                Group {
                    if landscape {
                        landscapeContent(geo: geo)
                    } else {
                        portraitContent(geo: geo)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showLibrary) {
            MusicLibraryView()
        }
        .onAppear {
            angleAtPause = player.currentTime * 52
            playStartedAt = Date()
        }
        .onChange(of: player.isPlaying) { _, playing in
            if playing {
                playStartedAt = Date()
            } else {
                let elapsed = Date().timeIntervalSince(playStartedAt) * 52
                angleAtPause = (angleAtPause + elapsed).truncatingRemainder(dividingBy: 360)
            }
        }
        .onChange(of: player.title) { _, _ in
            angleAtPause = 0
            playStartedAt = Date()
        }
        .onChange(of: player.currentTime) { _, time in
            if !player.isPlaying {
                angleAtPause = time * 52
            }
        }
    }

    // MARK: - 竖屏 / 横屏

    private func portraitContent(geo: GeometryProxy) -> some View {
        let turntableSide = max(120, min(
            geo.size.width - 46,
            MistMetric.turntableMax,
            geo.size.height * 0.47
        ))
        return VStack(spacing: 0) {
            topBar
            Spacer(minLength: 4)
            turntable(side: turntableSide)
            Spacer(minLength: 8)
            trackInfo
            transport
            deckFooter
        }
        .padding(.horizontal, 23)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private func landscapeContent(geo: GeometryProxy) -> some View {
        let turntableSide = max(120, min(
            geo.size.height * 0.72,
            geo.size.width * 0.46,
            MistMetric.turntableMax
        ))
        return VStack(spacing: 8) {
            topBar
            HStack(alignment: .center, spacing: 24) {
                turntable(side: turntableSide)
                VStack(alignment: .leading, spacing: 4) {
                    trackInfo
                    transport
                    deckFooter
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 23)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: - 顶栏

    private var topBar: some View {
        ZStack {
            Text("本地音乐")
                .font(MistType.navTitle)
                .foregroundStyle(.white)
                .lineLimit(1)

            HStack {
                deckCircleButton(systemName: "chevron.down", label: "收起播放器") {
                    dismiss()
                }
                Spacer()
                deckCircleButton(systemName: "list.bullet", label: "播放列表") {
                    showLibrary = true
                }
            }
        }
        .frame(height: 44)
    }

    private func deckCircleButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background {
                    Circle().fill(Color.white.opacity(0.10))
                }
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - 唱片区域

    private func turntable(side: CGFloat) -> some View {
        let discDiameter = side * MistMetric.turntableDiscRatio
        let tint = MistVinylTint.forTitle(player.title)
        return ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !player.isPlaying || reduceMotion)) { context in
                MistVinylDisc(
                    diameter: discDiameter,
                    angle: vinylAngle(at: context.date),
                    artwork: player.artwork,
                    tint: tint,
                    showsShadow: true
                )
            }
        }
        .frame(width: side, height: side)
        .overlay(alignment: .topTrailing) {
            MistTonearm(isPlaying: player.isPlaying)
                .frame(width: side * 0.14, height: side * 0.59)
                .padding(.top, side * 0.04)
                .padding(.trailing, side * 0.03)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.isPlaying ? "黑胶唱片正在转动，曲目 \(currentTitle)" : "黑胶唱片已暂停，曲目 \(currentTitle)")
    }

    private func vinylAngle(at date: Date) -> Double {
        if reduceMotion { return 0 }
        if player.isPlaying {
            return angleAtPause + date.timeIntervalSince(playStartedAt) * 52
        }
        return angleAtPause
    }

    // MARK: - 曲目信息与进度

    private var currentTitle: String {
        if !hasTrack { return "还没有播放" }
        return player.title.isEmpty ? "未知曲目" : player.title
    }

    private var currentSubtitle: String {
        if !hasTrack { return "从曲库选一张专辑或导入音频" }
        let sub = player.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return sub.isEmpty ? "黑胶唱片" : sub
    }

    private var trackInfo: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(currentTitle)
                .font(MistType.deckTitle)
                .foregroundStyle(.white)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)

            Text(currentSubtitle)
                .font(MistType.meta)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Text(timeText(player.currentTime))
                    .font(MistType.timecode)
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(minWidth: 34, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { min(max(player.currentTime, 0), max(player.duration, 0.01)) },
                        set: { value in
                            player.seek(to: value)
                            angleAtPause = value * 52
                            playStartedAt = Date()
                        }
                    ),
                    in: 0...max(player.duration, 0.01)
                )
                .tint(.white)
                .disabled(player.duration <= 0)
                .accessibilityLabel("播放进度")
                .accessibilityValue("\(timeText(player.currentTime)) / \(timeText(player.duration))")

                Text(timeText(player.duration))
                    .font(MistType.timecode)
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(minWidth: 34, alignment: .trailing)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 5)
    }

    // MARK: - 控制

    private var transport: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!hasTrack)
            .opacity(hasTrack ? 1 : 0.35)
            .accessibilityLabel("上一首")

            Spacer(minLength: 0)

            Button {
                if hasTrack {
                    player.togglePlayPause()
                } else {
                    showLibrary = true
                }
            } label: {
                Image(systemName: hasTrack ? (player.isPlaying ? "pause.fill" : "play.fill") : "music.note.list")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color(red: 0.067, green: 0.125, blue: 0.196))
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(.white))
                    .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasTrack ? (player.isPlaying ? "暂停" : "播放") : "打开曲库")

            Spacer(minLength: 0)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!hasTrack)
            .opacity(hasTrack ? 1 : 0.35)
            .accessibilityLabel("下一首")

            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
    }

    private var deckFooter: some View {
        HStack(spacing: 8) {
            Button {
                player.mode = player.mode.next
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: player.mode.icon)
                        .font(.system(size: 14, weight: .semibold))
                    Text(player.mode.title)
                        .font(MistType.compactControl)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放模式：\(player.mode.title)")

            Spacer(minLength: 0)

            Button {
                showLibrary = true
            } label: {
                HStack(spacing: 4) {
                    Text("播放列表")
                        .font(MistType.compactControl)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开播放列表与曲库")
        }
        .padding(.horizontal, 8)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.08))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        }
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
