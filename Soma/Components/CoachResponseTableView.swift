import SwiftUI

/// 含表格的完成态回复：同一条消息里组合文本块和本地表格，不把表格拆成多条消息。
struct CoachResponseBlocksView: View {
    let document: CoachResponseDocument
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 10) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, index: index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .accessibilityIdentifier("coach-completed-agent-markdown")
    }

    @ViewBuilder
    private func blockView(_ block: CoachResponseBlock, index: Int) -> some View {
        switch block {
        case let .heading(level, text):
            if index > 0 {
                Divider()
            }
            Text(text)
                .font(headingFont(level))
                .foregroundStyle(AppTheme.accent)
                .fixedSize(horizontal: false, vertical: true)
        case let .paragraph(text):
            Text(inlineAttributed(text))
                .font(bodyFont)
                .foregroundStyle(AppTheme.accent)
                .lineSpacing(compact ? 2 : 4)
                .fixedSize(horizontal: false, vertical: true)
        case let .unorderedList(items):
            listView(items, ordered: false)
        case let .orderedList(items):
            listView(items, ordered: true)
        case .divider:
            Divider()
        case let .table(headers, rows):
            CoachResponseTableView(headers: headers, rows: rows, compact: compact)
        }
    }

    private func listView(_ items: [String], ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 2.5 : 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { itemIndex, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(ordered ? "\(itemIndex + 1)." : "•")
                        .font(compact ? .caption2 : .subheadline)
                        .foregroundStyle(AppTheme.accent.opacity(0.65))
                    Text(inlineAttributed(item))
                        .font(bodyFont)
                        .foregroundStyle(AppTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var bodyFont: Font {
        compact ? .caption2 : .subheadline.weight(.light)
    }

    private func headingFont(_ level: Int) -> Font {
        if compact {
            return .caption.weight(.semibold)
        }
        return level == 1 ? .title3.weight(.medium) : .headline.weight(.medium)
    }

    private func inlineAttributed(_ content: String) -> AttributedString {
        CoachTextRenderCache.attributedText(for: content)
    }
}

struct CoachResponseTableView: View {
    let headers: [String]
    let rows: [[String]]
    var compact = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: compact ? 8 : 12, verticalSpacing: compact ? 6 : 8) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        cell(header, header: true)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, value in
                            cell(value, header: false)
                        }
                    }
                }
            }
            .padding(compact ? 6 : 8)
        }
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppTheme.separator, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("coach-response-table")
    }

    private func cell(_ text: String, header: Bool) -> some View {
        Text(inlineAttributed(text))
            .font(header ? headerFont : cellFont)
            .foregroundStyle(AppTheme.accent)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: compact ? 56 : 72, alignment: .leading)
    }

    private var headerFont: Font {
        compact ? .caption2.weight(.medium) : .subheadline.weight(.medium)
    }

    private var cellFont: Font {
        compact ? .caption2 : .subheadline.weight(.light)
    }

    private func inlineAttributed(_ content: String) -> AttributedString {
        CoachTextRenderCache.attributedText(for: content)
    }
}
