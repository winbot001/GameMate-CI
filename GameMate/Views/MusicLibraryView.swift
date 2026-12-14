import SwiftUI
import MediaPlayer
import UniformTypeIdentifiers

/// 曲库：专辑网格 + 导入的音频，从播放页右上角进
struct MusicLibraryView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case albums = "专辑"
        case files = "导入文件"

        var id: String { rawValue }
    }

    @Environment(AudioPlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var library = MusicLibraryService()
    @State private var imports = ImportedMusicStore()
    @State private var mode: Mode = .albums
    @State private var showImporter = false
    @State private var searchText = ""

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    SegmentedBar(items: Mode.allCases, title: { $0.rawValue }, selection: $mode)

                    switch mode {
                    case .albums:
                        albumsContent
                    case .files:
                        filesContent
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .background(AppBackground())
            .navigationTitle("曲库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                if library.isAuthorized && library.albums.isEmpty {
                    library.loadAlbums()
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    imports.importFiles(urls)
                }
            }
            .alert("导入", isPresented: importAlertBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(imports.errorMessage ?? "")
            }
        }
    }

    // MARK: - 专辑

    @ViewBuilder
    private var albumsContent: some View {
        if library.isAuthorized {
            if !library.albums.isEmpty {
                TextField("搜索专辑或歌手", text: $searchText)
                    .font(.gmBody)
                    .autocorrectionDisabled()
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .background {
                        Color.clear
                            .softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
            }

            if filteredAlbums.isEmpty {
                EmptyStateView(
                    icon: "square.stack",
                    title: "没有可播放的专辑",
                    message: library.errorMessage ?? "手机里还没有下载到「音乐」App 的专辑"
                )
                .card()
            } else {
                LazyVGrid(columns: columns, spacing: Space.l) {
                    ForEach(filteredAlbums) { album in
                        Button {
                            play(album)
                        } label: {
                            albumCell(album)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else {
            VStack(spacing: Space.m) {
                Image(systemName: "lock.shield")
                    .font(.gmIcon(28))
                    .foregroundStyle(Theme.tertiaryText)
                Text("允许访问音乐资料库后，就能直接播放手机里已下载的专辑")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                Button {
                    Task { await library.requestAccess() }
                } label: {
                    Text("授权访问")
                        .font(.gmControl)
                        .padding(.horizontal, Space.l)
                        .padding(.vertical, Space.s)
                        .background(Capsule().fill(GlassSoft.selectionGradient))
                        .foregroundStyle(Theme.onAccent)
                }
                .buttonStyle(.plain)
                if let message = library.errorMessage {
                    Text(message)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.xl)
            .card()
        }
    }

    private func albumCell(_ album: MusicLibraryService.Album) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            albumArtwork(album)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(album.title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Text("\(album.artist) · \(album.count) 首")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func albumArtwork(_ album: MusicLibraryService.Album) -> some View {
        if let image = album.artwork?.image(at: CGSize(width: 400, height: 400)) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Theme.gradient
                Image(systemName: "opticaldisc")
                    .font(.gmIcon(34))
                    .foregroundStyle(Theme.onAccent.opacity(0.85))
            }
        }
    }

    private var filteredAlbums: [MusicLibraryService.Album] {
        guard !searchText.isEmpty else { return library.albums }
        return library.albums.filter { album in
            album.title.localizedCaseInsensitiveContains(searchText)
                || album.artist.localizedCaseInsensitiveContains(searchText)
        }
    }

    private func play(_ album: MusicLibraryService.Album) {
        player.playLibrary(album.items, startIndex: 0)
        dismiss()
    }

    // MARK: - 导入的文件

    private var filesContent: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Button {
                showImporter = true
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "square.and.arrow.down")
                    Text("从「文件」导入音频")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)
                .card(padding: Space.m)
            }
            .buttonStyle(.plain)

            if imports.tracks.isEmpty {
                EmptyStateView(
                    icon: "folder",
                    title: "还没有导入音频",
                    message: "支持 mp3 / m4a / flac / wav 等格式，导入后存在 App 内部"
                )
                .card()
            } else {
                let tracks = imports.tracks
                GroupCard {
                    ForEach(Array(tracks.enumerated()), id: \.element) { index, url in
                        GroupRow(showDivider: index < tracks.count - 1) {
                            Button {
                                player.playFiles(tracks, startIndex: index)
                                dismiss()
                            } label: {
                                fileRow(url)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("删除", role: .destructive) {
                                    imports.delete(url)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func fileRow(_ url: URL) -> some View {
        HStack(spacing: Space.m) {
            ZStack {
                Theme.cardHigh
                Image(systemName: "waveform")
                    .font(.gmIcon(15))
                    .foregroundStyle(Theme.accentText)
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(ImportedMusicStore.displayName(url))
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(ImportedMusicStore.fileSize(url))
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }
            Spacer(minLength: Space.xs)
            Image(systemName: "play.circle.fill")
                .font(.gmIcon(22))
                .foregroundStyle(Theme.accentText)
        }
    }

    private var importAlertBinding: Binding<Bool> {
        Binding(
            get: { imports.errorMessage != nil },
            set: { newValue in
                if !newValue { imports.errorMessage = nil }
            }
        )
    }
}
