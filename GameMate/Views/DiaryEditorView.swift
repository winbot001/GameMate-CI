import SwiftUI
import PhotosUI
import UIKit

/// 参考 iOS 备忘录：标题在上、正文在下、可以插图
struct DiaryEditorView: View {
    @Environment(DiaryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var bodyText: String
    @State private var workLink: WorkLink?
    @State private var images: [String]
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var showVoice = false

    /// 本次新加进来的图片，取消时要删掉，别在磁盘上留垃圾
    @State private var addedImages: [String] = []
    @State private var saved = false
    @State private var confirmDiscard = false

    private let original: DiaryEntry?
    private let initialTitle: String
    private let initialBody: String
    private let initialImages: [String]

    /// entry 为 nil 时可传 draftText 预填：夜间通知「改一句」用它打开草稿，
    /// 保存时仍走「新增日记」而不是编辑不存在的旧条目。
    init(entry: DiaryEntry?, draftText: String = "") {
        let base = entry ?? DiaryEntry()
        let seedText = entry == nil && !draftText.isEmpty ? draftText : base.text
        let lines = seedText.components(separatedBy: .newlines)
        let titleIndex = lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        if let titleIndex {
            let titleValue = lines[titleIndex]
            let bodyValue = lines
                .dropFirst(titleIndex + 1)
                .joined(separator: "\n")
                .trimmingCharacters(in: .newlines)
            _title = State(initialValue: titleValue)
            _bodyText = State(initialValue: bodyValue)
            initialTitle = titleValue
            initialBody = bodyValue
        } else {
            _title = State(initialValue: "")
            _bodyText = State(initialValue: "")
            initialTitle = ""
            initialBody = ""
        }

        _images = State(initialValue: base.images)
        initialImages = base.images
        _workLink = State(initialValue: entry?.workLink)
        original = entry
    }

    private var isEditing: Bool { original != nil }

    private var isDirty: Bool {
        title != initialTitle || bodyText != initialBody || images != initialImages || workLink != original?.workLink
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBody: String {
        bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool { !trimmedTitle.isEmpty || !trimmedBody.isEmpty || !images.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    TextField("标题", text: $title, axis: .vertical)
                        .font(.gmCompactPageTitle.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)

                    WorkLinkField(link: $workLink).font(.subheadline)
                    Text(dateLine)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)

                    Rectangle()
                        .fill(Theme.stroke.opacity(0.5))
                        .frame(height: 1)

                    TextField("正文…", text: $bodyText, axis: .vertical)
                        .font(.gmBody)
                        .lineSpacing(4)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(minHeight: 200, alignment: .topLeading)

                    if !images.isEmpty {
                        imageGrid
                    }

                    HStack(spacing: Space.m) {
                        Button {
                            showVoice = true
                        } label: {
                            toolLabel("语音输入", icon: "waveform")
                        }
                        .buttonStyle(.plain)

                        PhotosPicker(selection: $pickedItems, maxSelectionCount: 6, matching: .images) {
                            toolLabel("添加照片", icon: "photo")
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)
                    }
                    .padding(.top, Space.s)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .background(AppBackground())
            .navigationTitle(isEditing ? "编辑日记" : "新日记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if isDirty {
                            confirmDiscard = true
                        } else {
                            discardUnsavedImages()
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .sheet(isPresented: $showVoice) {
                VoiceInputSheet(hint: "说说今天发生了什么，说完写进正文") { spoken in
                    append(spoken)
                }
            }
            .onChange(of: pickedItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await importImages(items) }
            }
            .onDisappear {
                if !saved { discardUnsavedImages() }
            }
            .interactiveDismissDisabled(isDirty)
            .alert("放弃未保存的修改？", isPresented: $confirmDiscard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃", role: .destructive) { dismiss() }
            } message: {
                Text("关闭后这次的文字和照片不会保存。")
            }
        }
    }

    private var dateLine: String {
        let date = original?.date ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func toolLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: icon)
                .font(.gmIcon(18, weight: .semibold))
            Text(text)
        }
        .font(.gmCompactControl)
        .foregroundStyle(Theme.accentText)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Capsule().fill(Theme.accentSoft))
    }

    private var imageGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 96), spacing: Space.s)],
            spacing: Space.s
        ) {
            ForEach(images, id: \.self) { name in
                ZStack(alignment: .topTrailing) {
                    LocalThumbnailImage(
                        path: DiaryImageStore.url(for: name).path,
                        width: 104,
                        height: 104
                    )

                    Button {
                        removeImage(name)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.gmIcon(18))
                            .symbolRenderingMode(.palette)
                            // 图片编辑层：白字压在 55% 黑色蒙版上，属于内容层而非主题 chrome，
                            // 深浅两种外观都保持这套黑白叠加，避免文字被照片吞掉。
                            .foregroundStyle(.white, Color.black.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                }
            }
        }
        .padding(.top, Space.s)
    }

    // MARK: - 动作

    private func importImages(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let name = DiaryImageStore.save(image) else { continue }
            images.append(name)
            addedImages.append(name)
        }
        pickedItems = []
    }

    private func removeImage(_ name: String) {
        images.removeAll { $0 == name }
        if addedImages.contains(name) {
            addedImages.removeAll { $0 == name }
            DiaryImageStore.delete(name)
        }
    }

    private func discardUnsavedImages() {
        DiaryImageStore.delete(names: addedImages)
        addedImages = []
    }

    private func append(_ spoken: String) {
        if bodyText.isEmpty {
            bodyText = spoken
        } else {
            bodyText += "\n" + spoken
        }
    }

    private func save() {
        let combined = [trimmedTitle, trimmedBody]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        var entry = original ?? DiaryEntry()
        entry.workLink = workLink
        entry.text = combined
        entry.images = images

        if isEditing {
            let previous = original
            store.update(entry)
            if let previous {
                ActionReceiptStore.shared.record(
                    action: "diary.update",
                    target: entry.title,
                    summary: "更新日记「\(entry.title)」",
                    payload: .restoreDiary(previous)
                )
            }
        } else {
            entry.date = Date()
            store.add(entry)
            ActionReceiptStore.shared.record(
                action: "diary.write",
                target: entry.title,
                summary: "记了一篇日记",
                payload: .removeDiary(entry.id)
            )
        }

        Haptics.success()
        saved = true
        dismiss()
    }
}
