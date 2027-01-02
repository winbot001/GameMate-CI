import SwiftUI
import UIKit

/// 日记保存后的只读预览：像一页排版好的日记，不再直接进编辑框。
struct DiaryPreviewView: View {
    @Environment(DiaryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let entryID: UUID
    private let initial: DiaryEntry
    @State private var editing = false

    init(entry: DiaryEntry) {
        entryID = entry.id
        initial = entry
    }

    private var entry: DiaryEntry {
        store.entries.first { $0.id == entryID } ?? initial
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.title.isEmpty ? "无题" : entry.title)
                            .font(.title.bold())
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(dateLine)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    Rectangle()
                        .fill(Theme.stroke.opacity(0.45))
                        .frame(height: 1)

                    if !bodyText.isEmpty {
                        Text(bodyText)
                            .font(.body)
                            .lineSpacing(7)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    if !entry.images.isEmpty {
                        imageGrid
                    }

                    if let link = entry.workLink?.source, let url = link.url {
                        Link(destination: url) {
                            Label(link.title ?? url.absoluteString, systemImage: "link").lineLimit(2)
                        }
                    }
                    Text("\(bodyText.count) 字")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .whaleCard()
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("日记预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        var changed = entry
                        changed.isStarred.toggle()
                        store.update(changed)
                    } label: {
                        Image(systemName: entry.isStarred ? "star.fill" : "star")
                            .foregroundStyle(entry.isStarred ? Color.orange : .secondary)
                    }.accessibilityLabel(entry.isStarred ? "移除星标" : "添加星标")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("编辑") { editing = true }
                }
            }
            .sheet(isPresented: $editing) {
                DiaryEditorView(entry: entry)
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private var bodyText: String {
        let lines = entry.text.components(separatedBy: .newlines)
        guard let titleIndex = lines.firstIndex(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else {
            return ""
        }
        return lines
            .dropFirst(titleIndex + 1)
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    private var dateLine: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: entry.date)
    }

    private var imageGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 120), spacing: Space.s)],
            spacing: Space.s
        ) {
            ForEach(entry.images, id: \.self) { name in
                LocalThumbnailImage(
                    path: DiaryImageStore.url(for: name).path,
                    height: 140
                )
            }
        }
        .padding(.top, Space.xs)
    }
}
