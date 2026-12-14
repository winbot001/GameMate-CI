import Foundation

/// 实时语音里判断一句话是不是「要 App 做事 / 查实时事实」。
/// 火山实时对话接口没有工具调用，这类句子改走本地大模型 + 23 工具链执行，
/// 用真实数据回答，再用同一套音色念回来。
///
/// 规则宁可多命中：多走一次本地工具链只是慢一点；
/// 漏判则会让火山模型用聊天口吻「假装」完成操作，这是最不能接受的。
enum VoiceCommandRouter {
    private static let domainKeywords = [
        // 闹钟与提醒
        "闹钟", "提醒", "叫我", "喊我", "起床", "别忘",
        // 待办、日程与定时任务
        "待办", "日程", "安排", "计划", "清单", "复盘", "任务",
        "定时", "定期", "每天", "每周", "工作日", "每月", "提醒我",
        // 日记与备忘
        "日记", "记一下", "记下来", "记录一下", "备忘", "记住",
        // 天气
        "天气", "气温", "下雨", "带伞", "几度", "热不热", "冷吗", "冷不冷", "风力",
        // 行情与持仓
        "股票", "股价", "大盘", "行情", "自选", "持仓", "成本价", "基金",
        "多少钱", "涨停", "跌停", "赚了", "亏了", "汇率", "价格",
        // 资讯与榜单
        "新闻", "资讯", "热搜", "榜单", "排行", "头条", "热点", "最新",
        // 音乐
        "播放", "暂停", "下一首", "上一首", "音量", "声音",
        "放歌", "换一首", "来首", "听歌", "想听",
        // 页面
        "打开", "切换到", "回到",
        // 设置
        "设置",
        // GitHub / 开源 / 大模型 / 技术事实
        "github", "开源", "仓库", "readme", "项目", "模型", "大模型", "框架",
        "技术", "教程", "分析", "介绍", "推荐", "对比", "区别", "哪个好", "值不值",
        // 活动与身体状态
        "活动", "步数", "走了多少", "久坐", "睡眠", "运动", "专注", "手机使用",
        // 位置与附近
        "附近", "周边", "导航", "距离", "定位", "在哪", "位置"
    ]

    /// 单独出现也足以说明是操作 / 查询
    private static let strongVerbs = [
        "取消", "撤销", "删掉", "删除", "重来", "不要了", "停止播放", "关掉",
        "查一下", "查查", "搜一下", "搜搜", "帮我查", "帮我搜", "帮我看看", "看看"
    ]

    /// 只有同时出现时间词时，这些请求词才视为指令，避免「给我讲个笑话」误判
    private static let requestVerbs = [
        "帮我", "给我", "设", "麻烦", "设置", "设个", "设一个", "定个", "定一个",
        "添加", "加一个", "创建", "安排", "记下", "记录"
    ]

    /// 问句特征：查实时事实 / 分析项目时优先交给带工具的大脑
    private static let questionStarts = [
        "为什么", "怎么", "如何", "什么", "哪个", "哪些", "多少", "多久",
        "谁", "哪", "是不是", "有没有", "能不能", "可不可以", "要不要",
        "值不值", "怎么样"
    ]

    private static let timePattern = #"\d{1,2}\s*[点:：]\s*\d{0,2}|\d+\s*(分钟|小时|天|周)|明天|后天|大后天|今天|今晚|明早|明晚|每天|每周|工作日|每月|上午|下午|晚上|凌晨|睡前"#

    static func shouldRoute(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }

        let lowered = trimmed.lowercased()
        if domainKeywords.contains(where: { lowered.contains($0) }) { return true }
        if strongVerbs.contains(where: { lowered.contains($0) }) { return true }
        if hasTime(trimmed), requestVerbs.contains(where: { lowered.contains($0) }) { return true }
        if looksLikeQuestion(trimmed) { return true }
        return false
    }

    /// 口语问句：带问号 / 疑问语气 / 疑问开头 / 请求查证
    private static func looksLikeQuestion(_ text: String) -> Bool {
        if text.hasSuffix("？") || text.hasSuffix("?") { return true }
        if text.hasSuffix("吗") || text.hasSuffix("呢") { return true }
        if questionStarts.contains(where: { text.hasPrefix($0) }) { return true }
        return false
    }

    private static func hasTime(_ text: String) -> Bool {
        text.range(of: timePattern, options: .regularExpression) != nil
    }
}