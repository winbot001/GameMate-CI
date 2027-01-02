import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Observation

enum PlayMode: String, CaseIterable {
    case order
    case repeatOne
    case shuffle

    var title: String {
        switch self {
        case .order: return "列表循环"
        case .repeatOne: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    var icon: String {
        switch self {
        case .order: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    var next: PlayMode {
        switch self {
        case .order: return .repeatOne
        case .repeatOne: return .shuffle
        case .shuffle: return .order
        }
    }
}

@MainActor
@Observable
final class AudioPlayerService {
    /// 工具层要能控制正在播放的音乐，所以只保留一个实例
    static let shared = AudioPlayerService()

    enum Source: Equatable {
        case none
        case file
        case library
    }

    var source: Source = .none
    var title: String = ""
    var subtitle: String = ""
    var isPlaying: Bool = false
    var currentTime: Double = 0
    var duration: Double = 0
    /// App 内音量；只作用于本地文件，系统音乐仍由系统音量控制
    var volume: Double = 1 {
        didSet { applyVolume() }
    }
    /// 当前曲目封面，黑胶盘面用
    var artwork: UIImage?
    /// 播放模式，点界面上的模式按钮循环切换
    var mode: PlayMode = .order {
        didSet { applyMode() }
    }

    private var audioPlayer: AVAudioPlayer?
    private var fileQueue: [URL] = []
    private var fileIndex: Int = 0
    /// 仅 -seedMusicDemo 截图流程使用：界面演示状态，不加载真实音频
    private var isScreenshotDemo = false
    private var timer: Timer?
    private let systemPlayer = MPMusicPlayerController.systemMusicPlayer

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    // MARK: - 截图演示状态（仅 -seedMusicDemo）

    func applyScreenshotDemoIfNeeded() {
        guard ScreenshotMode.seedMusicDemo, source == .none else { return }
        source = .file
        title = "暮色湖畔"
        subtitle = "本地音乐 · 演示"
        duration = 228
        currentTime = 87
        isPlaying = true
        artwork = nil
        isScreenshotDemo = true
    }

    // MARK: - 导入的本地文件

    func playFiles(_ urls: [URL], startIndex: Int) {
        guard !urls.isEmpty else { return }
        systemPlayer.stop()
        fileQueue = urls
        fileIndex = min(max(startIndex, 0), urls.count - 1)
        source = .file
        playCurrentFile()
    }

    private func playCurrentFile() {
        guard fileIndex >= 0, fileIndex < fileQueue.count else {
            stop()
            return
        }
        let url = fileQueue[fileIndex]
        do {
            AudioSession.activatePlayback()
            let player = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            player.volume = Float(min(max(volume, 0), 1))
            player.play()
            audioPlayer = player
            artwork = nil
            title = url.deletingPathExtension().lastPathComponent
            subtitle = "本地文件"
            duration = player.duration
            currentTime = 0
            isPlaying = true
            startTimer()
        } catch {
            audioPlayer = nil
            isPlaying = false
            stopTimer()
            if fileIndex + 1 < fileQueue.count {
                fileIndex += 1
                playCurrentFile()
            } else {
                stop()
            }
        }
    }

    // MARK: - 系统音乐资料库

    func playLibrary(_ items: [MPMediaItem], startIndex: Int) {
        guard !items.isEmpty else { return }
        let index = min(max(startIndex, 0), items.count - 1)
        let item = items[index]
        audioPlayer?.stop()
        audioPlayer = nil
        AudioSession.activatePlayback()
        systemPlayer.setQueue(with: MPMediaItemCollection(items: items))
        systemPlayer.nowPlayingItem = item
        systemPlayer.play()
        source = .library
        applyMode()
        isPlaying = true
        artwork = item.artwork?.image(at: CGSize(width: 600, height: 600))
        title = item.title ?? "未知歌曲"
        subtitle = item.artist ?? "未知艺人"
        duration = item.playbackDuration
        currentTime = 0
        startTimer()
    }

    // MARK: - 播放控制

    func togglePlayPause() {
        if isScreenshotDemo {
            isPlaying.toggle()
            return
        }
        switch source {
        case .none:
            return
        case .file:
            guard let player = audioPlayer else { return }
            if player.isPlaying {
                player.pause()
                isPlaying = false
                stopTimer()
            } else {
                AudioSession.activatePlayback()
                player.play()
                isPlaying = true
                startTimer()
            }
        case .library:
            if isPlaying {
                systemPlayer.pause()
                isPlaying = false
                stopTimer()
            } else {
                AudioSession.activatePlayback()
                systemPlayer.play()
                isPlaying = true
                startTimer()
            }
        }
    }

    func next() {
        switch source {
        case .file:
            if mode == .shuffle, fileQueue.count > 1 {
                fileIndex = Int.random(in: 0..<fileQueue.count)
                playCurrentFile()
            } else if fileIndex + 1 < fileQueue.count {
                fileIndex += 1
                playCurrentFile()
            } else if mode == .order {
                fileIndex = 0
                playCurrentFile()
            } else {
                stop()
            }
        case .library:
            systemPlayer.skipToNextItem()
            syncLibrary()
        case .none:
            break
        }
    }

    func previous() {
        switch source {
        case .file:
            if fileIndex > 0 {
                fileIndex -= 1
                playCurrentFile()
            } else {
                audioPlayer?.currentTime = 0
                currentTime = 0
            }
        case .library:
            systemPlayer.skipToPreviousItem()
            syncLibrary()
        case .none:
            break
        }
    }

    private func applyVolume() {
        audioPlayer?.volume = Float(min(max(volume, 0), 1))
    }

    func seek(to seconds: Double) {
        if isScreenshotDemo {
            currentTime = min(max(seconds, 0), max(duration, 0))
            return
        }
        switch source {
        case .file:
            guard let player = audioPlayer, player.duration > 0 else { return }
            let clamped = min(max(seconds, 0), player.duration)
            player.currentTime = clamped
            currentTime = clamped
        case .library:
            guard duration > 0 else { return }
            let clamped = min(max(seconds, 0), duration)
            systemPlayer.currentPlaybackTime = clamped
            currentTime = clamped
        case .none:
            break
        }
    }

    func stop() {
        audioPlayer?.stop()
        audioPlayer = nil
        systemPlayer.stop()
        stopTimer()
        isPlaying = false
        currentTime = 0
        duration = 0
        artwork = nil
        title = ""
        subtitle = ""
        source = .none
    }

    // MARK: - 内部

    /// 系统播放器自己会处理循环和随机；本地文件在 next() 里手动处理
    private func applyMode() {
        guard source == .library else { return }
        systemPlayer.repeatMode = mode == .repeatOne ? .one : .all
        systemPlayer.shuffleMode = mode == .shuffle ? .songs : .off
    }

    private func syncLibrary() {
        if let item = systemPlayer.nowPlayingItem {
            title = item.title ?? title
            subtitle = item.artist ?? subtitle
            duration = item.playbackDuration
            currentTime = systemPlayer.currentPlaybackTime
        }
        isPlaying = systemPlayer.playbackState == .playing
        if !isPlaying {
            stopTimer()
        }
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        switch source {
        case .file:
            guard let player = audioPlayer else {
                stopTimer()
                return
            }
            currentTime = player.currentTime
            duration = player.duration
            isPlaying = player.isPlaying
            if !player.isPlaying && duration > 0 && currentTime >= duration - 0.2 {
                if mode == .repeatOne {
                    player.currentTime = 0
                    player.play()
                    isPlaying = true
                } else {
                    next()
                }
            }
        case .library:
            if let item = systemPlayer.nowPlayingItem {
                title = item.title ?? title
                subtitle = item.artist ?? subtitle
                duration = item.playbackDuration
            }
            currentTime = systemPlayer.currentPlaybackTime
            isPlaying = systemPlayer.playbackState == .playing
            if !isPlaying {
                stopTimer()
            }
        case .none:
            stopTimer()
        }
    }
}