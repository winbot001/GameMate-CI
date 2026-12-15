import SwiftUI
import PhotosUI
import UIKit

/// 从聊天页直接换背景：颜色 + 相册图，选完立刻生效
struct ChatBackgroundSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var pickedItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    ChatThemeSwatches()

                    PhotosPicker(selection: $pickedItem, matching: .images) {
                        HStack(spacing: Space.s) {
                            Image(systemName: "photo")
                            Text(ChatBackground.shared.image == nil ? "从相册选一张图" : "换一张图")
                            Spacer(minLength: 0)
                        }
                        .font(.gmControl)
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, Space.m)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.accentSoft)
                        )
                    }
                    .buttonStyle(.plain)

                    // 这一行始终占位：选完图后不能让面板高度变化，
                    // 否则 medium 档会跟着系统选图器一起上下弹
                    Button("移除背景图，回到纯色", role: .destructive) {
                        ChatBackground.shared.remove()
                    }
                    .font(.gmControl)
                    .disabled(ChatBackground.shared.image == nil)
                    .opacity(ChatBackground.shared.image == nil ? 0 : 1)

                    Text("选颜色会用渐变铺满；选图片会盖在颜色上面。只影响这一页。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("聊天背景")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: pickedItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        ChatBackground.shared.save(image)
                    }
                    pickedItem = nil
                }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
        .presentationDragIndicator(.visible)
    }
}