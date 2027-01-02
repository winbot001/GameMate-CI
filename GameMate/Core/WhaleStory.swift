import Foundation

/// 随应用附带的四篇可离线阅读的编辑精选。它们不属于用户创建的待办、日记或个人简报。
struct WhaleStory: Identifiable {
    let id: Int
    let category: String
    let author: String
    let title: String
    let text: String
    let summary: String
    let action: String

    var news: NewsItem {
        NewsItem(title: title, summary: text, link: nil, source: author, publishedAt: nil, imageURL: nil)
    }

    static let collection: [WhaleStory] = [
        WhaleStory(id: 0, category: "游戏美术", author: "美术手记", title: "风格化海面，如何做出光的层次？",
                   text: "先把镜头拉到玩家平时看海的位置。远处只留天光和深浅变化，中景用较慢的宽波纹交代风向，近处才加浪尖和泡沫。\n\n阳光的反射只需要出现在朝向光源的波峰上。试着先关掉泡沫，观察高光能否让人读出浪的起伏，再一点点加回岸边的白沫。\n\n最后固定镜头，分别截下近景、中景和远景。缩小看，海岸线和角色轮廓仍然清楚，就能把更多细节留给交互区域。",
                   summary: "远景留天光，中景表现风向，近景才加浪花。先关掉泡沫确认高光能读出波形，再用三张固定机位截图检查层次。", action: "对比海面近、中、远景的光影效果"),
        WhaleStory(id: 1, category: "开源工具", author: "开源周刊", title: "玻璃材质实验室，把折射调得更自然",
                   text: "在同一组灯光下对比三种厚度的玻璃，比单独调整一个折射参数更容易找到问题。\n\n给背景放一张方格纸，先看边缘弯曲，再观察粗糙度怎样影响远处的细节。",
                   summary: "固定灯光，用方格背景对比三种厚度，再独立调整粗糙度。", action: "做一组玻璃厚度对照图"),
        WhaleStory(id: 2, category: "独立游戏", author: "开发者笔记", title: "无对白叙事，怎么让玩家自己找到路？",
                   text: "把画面里最亮的一小块留给目的地，再在前景安排形状相近的道具，让玩家不看地图也能判断方向。\n\n请第一次玩的朋友走一遍路线，记录他们犹豫了多久。把路标挪到犹豫的位置，再测一次。",
                   summary: "让目标占据亮部，用重复的轮廓串联路径。把路标放在玩家犹豫的位置。", action: "测试一次不带引导线的关卡路线"),
        WhaleStory(id: 3, category: "灵感", author: "创作笔记", title: "收集一周的森林色彩，做一张情绪板",
                   text: "挑一张有远山、树林与湖面的照片，从每个区域各取两种颜色。先按明度分组，再考虑颜色本身。\n\n把同一组颜色试到三幅草图上，只保留每次都能帮你看清构图的那几种。",
                   summary: "从山、林、湖各取两色，先按明度分组，再放进三幅草图里验证。", action: "整理森林场景的六色样板"),
    ]

    static func story(for item: NewsItem) -> WhaleStory? {
        guard item.link == nil, item.publishedAt == nil, item.imageURL == nil else { return nil }
        return collection.first { $0.news == item }
    }

    static func story(for title: String) -> WhaleStory? {
        collection.first { $0.title == title }
    }
}

extension WorkSource {
    var offlineArticle: WhaleStory? {
        guard let storyID else { return nil }
        return WhaleStory.collection.first { $0.id == storyID }
    }

    var hasReadingTarget: Bool { url != nil || offlineArticle != nil || documentID != nil }
}
