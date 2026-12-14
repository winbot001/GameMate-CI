import Foundation

/// 等待中的「人味」文案：不暴露工具名，也不说「正在调用 xxx」。
/// 纯映射，方便单测保证文案始终是自然口语。
enum AssistantStatusCopy {
    /// 进度清单上的短标签
    static func label(for tool: String) -> String {
        switch tool {
        case "get_weather": return "看天气"
        case "get_my_location": return "定位"
        case "search_nearby": return "找附近"
        case "get_news": return "看资讯"
        case "get_rankings": return "拉榜单"
        case "web_search": return "联网核实"
        case "fetch_url": return "翻主页"
        case "remember": return "记下来"
        case "manage_todos": return "理待办"
        case "read_diary": return "读日记"
        case "get_stock": return "看行情"
        case "write_diary": return "写日记"
        case "update_todo": return "改待办"
        case "control_music": return "调音乐"
        case "plan_day": return "排日程"
        case "open_screen": return "打开页面"
        case "get_activity_status": return "看状态"
        case "github_repo_brief": return "读 GitHub 仓库"
        case "get_stock_quote": return "看行情"
        case "get_discover_feed": return "看探索页"
        case "get_footprint_summary": return "看足迹"
        case "manage_diary": return "理日记"
        case "save_user_rule": return "记规矩"
        default: return tool
        }
    }

    /// 等待中的一句人话
    static func thinking(for tool: String) -> String {
        switch tool {
        case "get_weather": return "抬头看看今天的天气…"
        case "get_my_location": return "先确认一下你在哪…"
        case "search_nearby": return "看看附近有什么…"
        case "get_news": return "翻翻今天的新鲜事…"
        case "get_rankings": return "顺手拉一下榜单…"
        case "web_search": return "联网帮你核实一下…"
        case "fetch_url": return "去翻一下它的主页和说明…"
        case "remember": return "把这件事记下来…"
        case "manage_todos": return "帮你理理待办…"
        case "read_diary": return "翻翻你最近写的…"
        case "get_stock": return "看看行情现在怎么样…"
        case "manage_position": return "更新一下你的持仓…"
        case "write_diary": return "帮你写进今天的日记…"
        case "update_todo": return "把待办改一下…"
        case "control_music": return "帮你把音乐调一下…"
        case "plan_day": return "对照天气和待办排一下今天…"
        case "open_screen": return "帮你打开…"
        case "get_activity_status": return "看看你今天走了多少步…"
        case "github_repo_brief": return "去读它的仓库说明…"
        case "get_stock_quote": return "看看行情现在怎么样…"
        case "get_discover_feed": return "翻翻探索页今天的东西…"
        case "get_footprint_summary": return "把最近的足迹拉出来看看…"
        case "manage_diary": return "翻翻你最近写的…"
        case "save_user_rule": return "把这条规矩记下来…"
        default: return "稍等，我理一下…"
        }
    }
}