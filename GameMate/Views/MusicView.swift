import SwiftUI
import MediaPlayer

/// 播放页：全屏、封面虚化作背景、中间转盘，控制条按网易云那种排法
struct MusicView: View {
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var showLibrary = false
    @State private var playStartedAt = Date()
    @State private var angleAtPause: Double = 0

    var body: some View {
        ZStack {
            background

            VStack(spacing: Space.l) {
                topBar
                Spacer(minLength: Space.m)
                disc
                Spacer(minLength: Space.m)
                meta
                progress
                controls
            }
            .padding(.horizontal, Space.l)
            .padding(.bottom, Space.l)
        }
        .sheet(isPresented: $showLibrary) {
            MusicLibraryView()
        }
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    // MARK: - 背景

    private var background: some View {
        ZStack {
            if let artwork = player.artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 48)
                    .opacity(0.65)
                    .ignoresSafeArea()
            } else {
                Theme.gradient
                    .ignoresSafeArea()
            }

            LinearGradient(
                // 播放页是沉浸式黑胶场景：封面 / 深色渐隐之上统一用白字，
                // 这里是有意保留的「器物黑 + 白字」，不参与苔原绿主题色板。
                colors: [Color.black.opacity(0.20), Color.black.opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(spacing: Space.s) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.gmIcon(20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起")

            Spacer()

            VStack(spacing: 1) {
                Text("正在播放")
                    .font(.gmMeta.weight(.medium))
                    .foregroundStyle(.white.opacity(0.7))
                Text(player.source == .none ? "还没开始" : (player.title.isEmpty ? "未知曲目" : player.title))
                    .font(.gmMeta.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: 220)

            Spacer()

            Button {
                showLibrary = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.gmIcon(20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开曲库")
        }
    }

    // MARK: - 转盘

    private var disc: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !player.isPlaying || reduceMotion)) { context in
            let angle = reduceMotion ? angleAtPause : angleAtPause
                + (player.isPlaying ? context.date.timeIntervalSince(playStartedAt) * 12 : 0)
            vinylDisc
                .rotationEffect(.degrees(angle))
        }
        .frame(width: 292, height: 292)
        .onChange(of: player.isPlaying) { _, playing in
            if playing {
                playStartedAt = Date()
            } else {
                angleAtPause = (angleAtPause + Date().timeIntervalSince(playStartedAt) * 12)
                    .truncatingRemainder(dividingBy: 360)
            }
        }
        .onChange(of: player.title) { _, _ in
            angleAtPause = 0
            playStartedAt = Date()
        }
    }

    private var vinylDisc: some View {
        ZStack {
            Circle()
                .fill(Theme.vinyl)

            ForEach(1..<6) { ring in
                Circle()
                    .strokeBorder(Color.white.opacity(0.045), lineWidth: 1.2)
                    .padding(CGFloat(ring) * 18)
            }

            cover
                .frame(width: 176, height: 176)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

            Circle()
                .fill(Theme.vinyl)
                .frame(width: 18, height: 18)
        }
        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
    }

    @ViewBuilder
    private var cover: some View {
        if let artwork = player.artwork {
            Image(uiImage: artwork)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Theme.gradient
                Image(systemName: "music.note")
                    .font(.gmIcon(44))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    // MARK: - 曲目信息

    private var meta: some View {
        VStack(spacing: 4) {
            Text(player.title.isEmpty ? "还没开始播放" : player.title)
                .font(.gmCompactPageTitle.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(player.subtitle.isEmpty ? "点右上角打开曲库，选一张专辑" : player.subtitle)
                .font(.gmMeta)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 进度

    private var progress: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { player.currentTime },
                    set: { player.seek(to: $0) }
                ),
                in: 0...max(player.duration, 0.01)
            )
            .tint(.white)
            .disabled(player.duration <= 0)

            HStack {
                Text(timeString(player.currentTime))
                Spacer()
                Text(timeString(player.duration))
            }
            .font(.gmMeta)
            .foregroundStyle(.white.opacity(0.6))
            .monospacedDigit()
        }
    }

    // MARK: - 控制条

    private var controls: some View {
        HStack(spacing: Space.xl) {
            Button {
                player.mode = player.mode.next
            } label: {
                Image(systemName: player.mode.icon)
                    .font(.gmIcon(20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.mode.title)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.gmIcon(26))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.plain)
            .disabled(player.source == .none)
            .opacity(player.source == .none ? 0.4 : 1)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.gmIcon(30, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(.white))
            }
            .buttonStyle(.plain)
            .disabled(player.source == .none)
            .opacity(player.source == .none ? 0.4 : 1)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.gmIcon(26))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.plain)
            .disabled(player.source == .none)
            .opacity(player.source == .none ? 0.4 : 1)

            Button {
                showLibrary = true
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.gmIcon(20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("曲库")
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
