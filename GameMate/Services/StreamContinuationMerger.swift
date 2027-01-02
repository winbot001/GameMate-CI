import Foundation

/// 断流续写的拼接器。纯函数，零 UI、零网络。
///
/// 模型被要求「接着写」时常见三种情况：
/// 1. 直接续上（两句之间没有重叠）；
/// 2. 把断点前的最后一句 / 半句重新吐一遍再继续（需要去重）；
/// 3. 整段从头重写（`continuation` 以 `existing` 开头，直接取新文本）。
///
/// 拼接只在「同一条气泡」内发生：不新增消息、不改时间。
enum StreamContinuationMerger {
    /// 最大回看重叠长度：够覆盖一两句，又不会被超大文本拖慢
    static let maxOverlap = 600

    static func merge(existing: String, continuation: String) -> String {
        // 空续写 / 只吐了空白：保持原样，绝不把已保留的半截冲掉
        guard !continuation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return existing
        }
        guard !existing.isEmpty else {
            return continuation.trimmingCharacters(in: .newlines)
        }

        // 模型整段重写：新文本已经把前文包含进去了，直接用新的
        if continuation.hasPrefix(existing) {
            return continuation
        }

        let overlap = overlapLength(existing: existing, continuation: continuation)
        var addition = overlap > 0 ? String(continuation.dropFirst(overlap)) : continuation

        // 断点处两边都带换行时只留一个，别拼出空行
        if existing.hasSuffix("\n"), addition.hasPrefix("\n") {
            addition = String(addition.dropFirst())
        }
        return existing + addition
    }

    /// `existing` 的后缀与 `continuation` 的前缀最长重合长度
    static func overlapLength(existing: String, continuation: String) -> Int {
        let left = Array(existing)
        let right = Array(continuation)
        let limit = min(left.count, right.count, maxOverlap)
        guard limit > 0 else { return 0 }

        var length = limit
        while length > 0 {
            let suffix = left[(left.count - length)...]
            let prefix = right[0..<length]
            if suffix.elementsEqual(prefix) {
                return length
            }
            length -= 1
        }
        return 0
    }

    /// 续写还没结束时给界面的预览：已保留正文 + 新流入的片段
    static func preview(existing: String, buffered: String) -> String {
        merge(existing: existing, continuation: buffered)
    }
}