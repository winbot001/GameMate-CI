import Foundation

/// 一轮里做过的事，按发生顺序记下来
enum TraceItem: Equatable {
    case label(String)
    case place
    case search
}

/// 把这一轮的动作压成一行。纯函数，方便单测——界面上看到的就是这里算出来的。
enum AssistantTrace {
    static let maxSegments = 4

    static func line(_ items: [TraceItem], placeName: String?, sourceCount: Int) -> String? {
        var bits: [String] = []
        var seenLabels = Set<String>()
        var placed = false
        var searched = false

        for item in items {
            switch item {
            case .label(let text):
                guard seenLabels.insert(text).inserted else { continue }
                bits.append(text)

            case .place:
                guard !placed else { continue }
                placed = true
                if let placeName, !placeName.isEmpty {
                    bits.append("定位到「\(placeName)」")
                } else {
                    bits.append("定了位")
                }

            case .search:
                guard !searched else { continue }
                searched = true
                bits.append(sourceCount > 0 ? "搜索了 \(sourceCount) 个来源" : "联网搜了")
            }
        }

        guard !bits.isEmpty else { return nil }

        guard bits.count > maxSegments else {
            return bits.joined(separator: " · ")
        }

        let head = bits.prefix(maxSegments - 1).joined(separator: " · ")
        return head + " · 还有 \(bits.count - maxSegments + 1) 项"
    }
}
