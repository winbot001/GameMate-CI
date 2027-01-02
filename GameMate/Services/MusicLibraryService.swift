import Foundation
import MediaPlayer
import Observation

@MainActor
@Observable
final class MusicLibraryService {
    struct Album: Identifiable {
        let id: MPMediaEntityPersistentID
        let title: String
        let artist: String
        let artwork: MPMediaItemArtwork?
        let items: [MPMediaItem]

        var count: Int { items.count }
    }

    var status: MPMediaLibraryAuthorizationStatus = MPMediaLibrary.authorizationStatus()
    var songs: [MPMediaItem] = []
    var albums: [Album] = []
    var isLoading = false
    var errorMessage: String?

    var isAuthorized: Bool { status == .authorized }

    func requestAccess() async {
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<MPMediaLibraryAuthorizationStatus, Never>) in
            MPMediaLibrary.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
        status = result
        switch result {
        case .authorized:
            loadSongs()
            loadAlbums()
        case .denied, .restricted:
            errorMessage = "没有音乐资料库权限，可到「设置 › 隐私 › 媒体与 Apple Music」中开启"
        default:
            break
        }
    }

    func loadAlbums() {
        guard status == .authorized else { return }
        let query = MPMediaQuery.albums()
        let collections = query.collections ?? []
        albums = collections.compactMap { collection in
            let items = collection.items.filter { !$0.isCloudItem }
            guard let first = items.first else { return nil }
            return Album(
                id: first.albumPersistentID,
                title: first.albumTitle ?? "未知专辑",
                artist: first.albumArtist ?? first.artist ?? "未知艺人",
                artwork: first.artwork,
                items: items
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        if albums.isEmpty && errorMessage == nil {
            errorMessage = "音乐资料库里还没有已下载的专辑"
        }
    }

    func loadSongs() {
        guard status == .authorized else { return }
        isLoading = true
        defer { isLoading = false }
        let query = MPMediaQuery.songs()
        query.groupingType = .title
        let all = query.items ?? []
        songs = all.filter { !$0.isCloudItem }
        if songs.isEmpty {
            errorMessage = "音乐资料库里还没有已下载的歌曲"
        }
    }
}