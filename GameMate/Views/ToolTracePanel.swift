import SwiftUI
import UIKit

/// 执行中的实时胶囊：一条紧凑单行，让用户随时看得见鲸正在干活。
struct ToolTraceLivePill: View {
    let traces: [ChatToolTrace]
    let sourceCount: Int

    @State private var pulsing = false

    var body: some View {
        HStack(spacing: Space.s) {
            Circle()
                .fill(Theme.accentAlt)
                .frame(width: 7, height: 7)
                .opacity(pulsing ? 1 : 0.35)
                .animation(
                    .easeInOut(duration: 0.75).repeatForever(autoreverses: true),
                    value: pulsing
                )
                .onAppear { pulsing = true }

            Text(ChatToolTraceCopy.runningLine(traces: traces, sourceCount: sourceCount))
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(Color.clear.glassPill())
        .accessibilityLabel("正在处理")
    }
}

/// 单气泡顶部的「工具过程折叠卡」。
///
/// 默认折叠成一行轻量胶囊，不挡正文；点开才看到每一步的标题、入参摘要、状态、耗时，
/// 以及所有来源（每条都能直接点开核验）和独立的思考过程块。
struct ToolTracePanel: View {
    let traces: [ChatToolTrace]
    let sources: [ChatSourceLink]
    let reasoning: String?
    let reasoningSeconds: Double
    /// 点来源：默认交给系统浏览器 / 应用内 Safari
    var onOpen: (URL) -> Void = { UIApplication.shared.open($0) }

    @State private var expanded = false
    @State private var reasoningExpanded = false

    private var hasReasoning: Bool {
        !(reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 折叠时那一行字：没有工具/来源/思考流就整块不出现
    private var headerLine: String? {
        if let line = ChatToolTraceCopy.collapsedLine(
            traces: traces,
            sourceCount: sources.count,
            reasoningSeconds: reasoningSeconds
        ) {
            return line
        }
        return hasReasoning ? ChatToolTraceCopy.reasoningLine(seconds: reasoningSeconds) : nil
    }

    var body: some View {
        if let headerLine {
            VStack(alignment: .leading, spacing: Space.s) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.gmIcon(8, weight: .semibold))
                        Text(headerLine)
                            .font(.gmMeta.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Color.clear.glassPill())
                .accessibilityLabel(expanded ? "收起工具过程" : "展开工具过程")

                if expanded {
                    detail
                }
            }
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(traces) { trace in
                traceRow(trace)
            }

            if !sources.isEmpty {
                if !traces.isEmpty {
                    Rectangle().fill(Theme.stroke).frame(height: 0.5)
                }
                Text(sources.count == 1 ? "来源（点开核验）" : "\(sources.count) 个来源（点开核验）")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)

                ForEach(sources) { source in
                    sourceRow(source)
                }
            }

            if hasReasoning {
                if !traces.isEmpty || !sources.isEmpty {
                    Rectangle().fill(Theme.stroke).frame(height: 0.5)
                }
                reasoningBlock
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 14, padding: 0)
    }

    private func traceRow(_ trace: ChatToolTrace) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: icon(for: trace.status))
                .font(.gmIcon(12, weight: .semibold))
                .foregroundStyle(tint(for: trace.status))
                .frame(width: 16, height: 16)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(trace.displayTitle)
                    .font(.gmMeta.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)

                if !trace.querySummary.isEmpty {
                    Text(trace.querySummary)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }

                if !trace.resultBrief.isEmpty {
                    Text(trace.resultBrief)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 2) {
                Text(trace.status.label)
                    .font(.gmMicroBadge)
                    .foregroundStyle(tint(for: trace.status))

                if !trace.durationText.isEmpty {
                    Text(trace.durationText)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .frame(minHeight: 36)
    }

    private func sourceRow(_ source: ChatSourceLink) -> some View {
        Button {
            open(source)
        } label: {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: "globe")
                    .font(.gmIcon(11))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 16, height: 16)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(source.title.isEmpty ? source.domain : source.title)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)

                    if !source.snippet.isEmpty {
                        Text(source.snippet)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                    } else if !source.domain.isEmpty {
                        Text(source.domain)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                if source.isClickable {
                    Image(systemName: "arrow.up.right")
                        .font(.gmIcon(9, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.top, 3)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!source.isClickable)
        .accessibilityLabel("打开来源 \(source.title.isEmpty ? source.domain : source.title)")
    }

    /// 站内深链先交给 AppRouter；外链仍只放行 http(s)，再交给调用方打开
    private func open(_ source: ChatSourceLink) {
        guard let url = source.inAppLink ?? source.link else { return }
        if AppRouter.shared.handle(url) { return }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return
        }
        onOpen(url)
    }

    private var reasoningBlock: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { reasoningExpanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "brain.head.profile")
                        .font(.gmIcon(10))
                    Text(ChatToolTraceCopy.reasoningLine(seconds: reasoningSeconds))
                        .font(.gmMeta.weight(.medium))
                    Image(systemName: reasoningExpanded ? "chevron.up" : "chevron.down")
                        .font(.gmIcon(8, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.secondaryText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reasoningExpanded ? "收起思考过程" : "展开思考过程")

            if reasoningExpanded, let thinking = reasoning {
                Text(thinking)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func icon(for status: ChatToolTrace.Status) -> String {
        switch status {
        case .running: return "circle.dotted"
        case .success: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .fallback: return "arrow.triangle.2.circlepath"
        }
    }

    private func tint(for status: ChatToolTrace.Status) -> Color {
        switch status {
        case .running: return Theme.tertiaryText
        case .success: return Theme.accentText
        case .failed: return Theme.warning
        case .fallback: return Theme.warm
        }
    }
}