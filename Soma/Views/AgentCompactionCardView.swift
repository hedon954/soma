import SwiftData
import SwiftUI

/// 教练页独立的「上下文压缩结果卡片」。
/// 压缩进行中实时展示触发原因与范围；完成后默认收起为一行紧凑摘要，
/// 点击展开即可用原生 Markdown 阅读并复制本次压缩结果，方便排查异常。
struct AgentCompactionCardView: View {
    let item: AgentTurnItem
    var traceID: UUID?
    @State private var isExpanded = false

    private var presentation: AgentCompactionPresentation {
        AgentCompactionPresentation.make(for: item)
    }

    private var secondaryInk: Color {
        AppTheme.accent.opacity(0.68)
    }

    private var accentColor: Color {
        switch item.status {
        case .failed, .cancelled:
            AppTheme.vitalAccent
        case .running, .succeeded:
            AppTheme.trendAccent
        }
    }

    private var badgeBackground: Color {
        switch item.status {
        case .failed, .cancelled:
            AppTheme.vitalSoftTint
        case .running, .succeeded:
            AppTheme.trendSoftTint
        }
    }

    var body: some View {
        let model = presentation
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 4) {
                if model.hasExpandableContent {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        headerContent(model, showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.accessibilityLabel)
                    .accessibilityValue(isExpanded ? "已展开" : "已收起")
                    .accessibilityHint(isExpanded ? "收起压缩结果详情" : "展开查看压缩结果详情")
                } else {
                    headerContent(model, showsChevron: false)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(model.accessibilityLabel)
                }

                if let traceID {
                    CompactionTraceLink(
                        traceID: traceID,
                        operationID: item.operationID,
                        itemID: item.id
                    )
                }
            }

            if isExpanded, model.hasExpandableContent {
                expandedBody(model)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            AppTheme.insetBackground,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppTheme.separator.opacity(0.75), lineWidth: 0.75)
        }
        .accessibilityIdentifier("agent-compaction-\(item.status.rawValue)")
        .accessibilityElement(children: .contain)
    }

    private func headerContent(
        _ model: AgentCompactionPresentation,
        showsChevron: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(badgeBackground)
                if item.status == .running {
                    ProgressView()
                        .controlSize(.small)
                        .tint(accentColor)
                } else {
                    Image(systemName: model.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                if !model.subtitle.isEmpty {
                    Text(model.subtitle)
                        .font(.caption)
                        .foregroundStyle(item.status == .failed ? AppTheme.vitalAccent : secondaryInk)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 6)

            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(secondaryInk)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }

    private func expandedBody(_ model: AgentCompactionPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .padding(.top, 8)

            if !model.detailBadges.isEmpty {
                CompactionBadgeWrapLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(model.detailBadges) { badge in
                        HStack(spacing: 3) {
                            Text(badge.label)
                                .font(.caption2)
                                .foregroundStyle(secondaryInk)
                            Text(badge.value)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            AppTheme.cardBackground,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(AppTheme.separator.opacity(0.7), lineWidth: 0.5)
                        }
                    }
                }
            }

            if let summaryMarkdown = model.summaryMarkdown {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.mode == .mediaPrune ? "裁减说明" : "当前压缩摘要")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(secondaryInk)

                    CompactionSummaryMarkdownView(
                        markdown: summaryMarkdown,
                        secondaryInk: secondaryInk
                    )
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.cardBackground,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppTheme.separator.opacity(0.6), lineWidth: 0.5)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("agent-compaction-summary-body")
            }

            Text(model.footerNote)
                .font(.caption2)
                .foregroundStyle(secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 卡片内紧凑版受控 Markdown 排版：复用 `CoachResponseDocument.parse`，
/// 使用原生 `Divider()` 与紧凑字号（标题 `.caption`、正文 `.caption2`），适配手机窄屏阅读。
private struct CompactionSummaryMarkdownView: View {
    let markdown: String
    let secondaryInk: Color

    private var document: CoachResponseDocument {
        CoachResponseDocument.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case let .heading(_, text):
                    if index > 0 {
                        Divider()
                            .padding(.vertical, 2)
                    }
                    Text(text)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                case let .paragraph(text):
                    Text(inlineAttributed(text))
                        .font(.caption2)
                        .foregroundStyle(AppTheme.accent)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                case let .unorderedList(items):
                    VStack(alignment: .leading, spacing: 2.5) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text("•")
                                    .font(.caption2)
                                    .foregroundStyle(secondaryInk)
                                Text(inlineAttributed(item))
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accent)
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                case let .orderedList(items):
                    VStack(alignment: .leading, spacing: 2.5) {
                        ForEach(Array(items.enumerated()), id: \.offset) { itemIndex, item in
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text("\(itemIndex + 1).")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(secondaryInk)
                                Text(inlineAttributed(item))
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accent)
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                case .divider:
                    Divider()
                        .padding(.vertical, 2)
                case let .table(headers, rows):
                    CoachResponseTableView(headers: headers, rows: rows, compact: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func inlineAttributed(_ content: String) -> AttributedString {
        (try? AttributedString(
            markdown: content,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(content)
    }
}

private struct CompactionTraceLink: View {
    @Query private var traces: [AgentTrace]

    let operationID: String?
    let itemID: UUID

    init(traceID: UUID, operationID: String?, itemID: UUID) {
        self.operationID = operationID
        self.itemID = itemID
        var descriptor = FetchDescriptor<AgentTrace>(
            predicate: #Predicate { $0.id == traceID }
        )
        descriptor.fetchLimit = 1
        _traces = Query(descriptor)
    }

    var body: some View {
        if let trace = traces.first {
            NavigationLink {
                destination(for: trace)
            } label: {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.tint)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agent-compaction-trace-link")
            .accessibilityLabel("查看这次压缩的执行日志")
        }
    }

    @ViewBuilder
    private func destination(for trace: AgentTrace) -> some View {
        if let entry = matchingTimelineEntry(in: trace) {
            AgentTraceSpanDetailView(
                entry: entry,
                provider: trace.provider,
                model: trace.model
            )
        } else {
            AgentTraceDetailView(trace: trace)
        }
    }

    private func matchingTimelineEntry(in trace: AgentTrace) -> AgentTraceTimelineEntry? {
        var ordinal = 0
        for span in trace.spans {
            if span.kind == .compaction {
                ordinal += 1
            }
            let matchesOperation = operationID.map { span.operationID == $0 } ?? false
            if matchesOperation || span.id == itemID {
                return AgentTraceTimelineEntry(
                    span: span,
                    ordinal: max(1, ordinal),
                    traceStartedAt: trace.startedAt
                )
            }
        }
        return nil
    }
}

private struct CompactionBadgeWrapLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache _: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            totalWidth = max(totalWidth, currentX - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : totalWidth,
            height: currentY + lineHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal _: ProposedViewSize,
        subviews: Subviews,
        cache _: inout ()
    ) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

#Preview("压缩结果卡片") {
    ScrollView {
        VStack(spacing: 12) {
            AgentCompactionCardView(
                item: AgentTurnItem(
                    kind: .compaction,
                    status: .running,
                    operationID: "preview-running",
                    phase: .running,
                    title: "正在压缩更早对话…",
                    metadata: AgentCompactionMetadata(
                        trigger: .contextOverflow,
                        mode: .summary,
                        coveredTurnCount: 16,
                        newlyCompactedCount: 6,
                        remainingHistoryCount: 10
                    ).jsonString
                )
            )
            AgentCompactionCardView(
                item: AgentTurnItem(
                    kind: .compaction,
                    status: .succeeded,
                    operationID: "preview-succeeded",
                    phase: .completed,
                    title: "已压缩更早对话",
                    output: """
                    ## 1. 用户目标与近期诉求
                    - 减脂并保持力量训练。

                    ## 3. 用户纠错与偏好修订
                    - 用户纠正午餐米饭份量：「米饭只吃了一半」。
                    """,
                    metadata: AgentCompactionMetadata(
                        trigger: .rollingWindow,
                        mode: .summary,
                        strategy: .standardModel,
                        coveredTurnCount: 18,
                        newlyCompactedCount: 4,
                        remainingHistoryCount: 100,
                        summaryCharacters: 1420,
                        durationMilliseconds: 2350
                    ).jsonString
                )
            )
        }
        .padding()
    }
    .appPageBackground()
}
