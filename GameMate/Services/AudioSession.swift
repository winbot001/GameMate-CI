import Foundation
import AVFoundation

enum AudioSession {
    /// 播放音乐或朗读前调用：语音识别会把类别切成 .record 且不还原，
    /// 所以每次要用扬声器时都得显式切回 .playback。
    static func activatePlayback() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }
}