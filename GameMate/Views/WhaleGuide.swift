import SwiftUI

struct WhaleGuide: View {
    enum SectionKind: String { case pages = "界面总览", gestures = "手势指南", work = "体验事项与问鲸" }
    let section: SectionKind
    @State private var example: WorkDraft?

    private var steps: [(String, String, String)] {
        switch section {
        case .pages:
            return [
                ("sun.max.fill", "今天", "查看天气、当天的待办和阅读简报。下拉可以搜索。"),
                ("safari.fill", "探索", "打开文章，收藏到资料库，或带着文章内容问鲸。"),
                ("bubble.left.fill", "问鲸", "续接事项，讨论下一步，或发起实时对话。"),
                ("checkmark.square.fill", "行动", "按日期和旗标查看任务，点圆圈完成。"),
                ("book.fill", "足迹", "查看活动、完成记录、日记和资料库，管理记忆与设置。")
            ]
        case .gestures:
            return [
                ("arrow.right", "从左边缘向右滑", "在有返回按钮的详情页回到上一层。"),
                ("arrow.down", "向下拖动", "下拉表单顶部的把手关闭页面。下拉通话顶部则收起通话，声音继续。"),
                ("arrow.left.and.right", "横滑底栏", "滑到想去的标签再松手。"),
                ("arrowshape.turn.up.left", "右滑消息", "引用消息，再输入你的问题。"),
                ("hand.tap.fill", "长按消息", "将消息转待办、写日记或存资料。"),
                ("flag", "左滑待办", "添加或取消旗标，也可以选择删除。"),
                ("hand.tap", "长按待办", "打开编辑、完成和更多操作。")
            ]
        case .work:
            return [
                ("text.bubble", "说出想做的事", "可以对鲸说「明天下午三点提醒我检查海面倒影」。"),
                ("checklist", "确认安排", "核对事项、时间和要写入的内容，确认后再保存。"),
                ("checkmark.circle", "回到行动", "完成后点圆圈，打开事项可回看关联资料和对话。"),
                ("book", "从足迹接着聊", "查看完成记录，将需要保留的内容存为记忆。")
            ]
        }
    }

    var body: some View {
        let items = steps
        List {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: item.0).frame(width: 24).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.1).font(.headline)
                        Text(item.2).font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 6)
            }
            if section == .work {
                Section {
                    Button("试填一条待办") {
                        example = WorkDraft(tasks: ["检查海面倒影"], proposedName: "海面光影研究")
                    }
                } footer: {
                    Text("这是可编辑的真实草稿。取消不会保存，确认后会写入你的行动。")
                }
            }
        }.navigationTitle(section.rawValue).navigationBarTitleDisplayMode(.inline)
            .sheet(item: $example) { WorkComposer($0) }
    }
}
