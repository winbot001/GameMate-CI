import SwiftUI

struct AppDetailView: View {
    let item: AppRankItem
    let region: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var detail: AppStoreDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    header

                    if isLoading {
                        LoadingView().card()
                    } else if let errorMessage {
                        ErrorCard(message: errorMessage) {
                            Task { await load() }
                        }
                    } else if let detail {
                        if !detail.screenshots.isEmpty {
                            screenshots(detail)
                        }
                        if !detail.description.isEmpty {
                            description(detail)
                        }
                        if let notes = detail.releaseNotes, !notes.isEmpty {
                            releaseNotes(notes, version: detail.version)
                        }
                    }

                    openButton
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: Space.m) {
            RemoteImage(url: item.artworkURL, size: 76, corner: 18)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.gmTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                Text(item.developer)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)

                HStack(spacing: Space.s) {
                    Text("第 \(item.rank) 名")
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accentSoft))

                    if let detail {
                        if detail.rating > 0 {
                            Text(String(format: "%.1f 分", detail.rating))
                                .font(.gmMeta.weight(.medium))
                                .foregroundStyle(Theme.accentText)
                        }
                        if !detail.price.isEmpty {
                            Text(detail.price)
                                .font(.gmMeta.weight(.medium))
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - 截图

    private func screenshots(_ detail: AppStoreDetail) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("预览")
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)

            ScrollView(.horizontal) {
                HStack(spacing: Space.m) {
                    ForEach(detail.screenshots.prefix(6), id: \.self) { url in
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.cardHigh)
                            }
                        }
                        .frame(width: 168, height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: - 简介

    private func description(_ detail: AppStoreDetail) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("简介")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if let first = detail.genres.first {
                    Text(first)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

            Text(detail.description)
                .font(.gmBody)
                .lineSpacing(3)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func releaseNotes(_ notes: String, version: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(version.isEmpty ? "新版本" : "新版本 \(version)")
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)

            Text(notes)
                .font(.gmMeta)
                .lineSpacing(2)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: - 打开

    private var openButton: some View {
        Button {
            if let link = item.link {
                openURL(link)
            }
        } label: {
            Text("在 App Store 打开")
                .font(.gmControl)
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.m)
                .background(Capsule().fill(GlassSoft.selectionGradient))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 数据

    private func load() async {
        guard let trackId = item.trackId, !trackId.isEmpty else {
            isLoading = false
            errorMessage = "这条榜单缺少 App Store 编号，只能在 App Store 里查看"
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            detail = try await AppStoreDetailService.fetch(trackId: trackId, region: region)
        } catch {
            errorMessage = FriendlyError.text(error)
        }
    }
}
