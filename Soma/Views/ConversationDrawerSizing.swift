import SwiftUI
import UIKit

/// 历史抽屉按内容定宽，同一次打开期间只增不减。
struct ConversationDrawerSizing: Equatable {
    struct Row: Equatable {
        var title: CGFloat
        var time: CGFloat
    }

    static let rowInset: CGFloat = 10
    static let rowPadding: CGFloat = 12
    static let headerPadding: CGFloat = 18
    static let titleSpacing: CGFloat = 8

    private(set) var contentWidth: CGFloat = 0

    mutating func include(_ width: CGFloat) {
        contentWidth = max(contentWidth, width)
    }

    func width(including current: CGFloat) -> CGFloat {
        max(contentWidth, current)
    }

    static func limit(container: CGFloat) -> CGFloat {
        min(340, container * 0.84)
    }

    static func resolve(content: CGFloat, container: CGFloat) -> CGFloat {
        min(content.rounded(.up), limit(container: container))
    }

    /// `checkmark` 为勾选图标宽度；每行都预留，切换当前对话时宽度不变。
    static func contentWidth(rows: [Row], checkmark: CGFloat, header: CGFloat, footer: CGFloat = 0) -> CGFloat {
        let widest = rows.map { max($0.title + titleSpacing * 2 + checkmark, $0.time) }.max() ?? 0
        // 留 2pt 余量，避免取整后末字被截断。
        let row = widest + (rowInset + rowPadding) * 2 + 2
        return max(row, header + headerPadding * 2, footer > 0 ? footer + headerPadding * 2 : 0)
    }
}

struct ConversationDrawerMeasurer {
    private let traits: UITraitCollection

    init(_ size: DynamicTypeSize) {
        traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    }

    func contentWidth(sessions: [ConversationSession], isProcessing: Bool) -> CGFloat {
        let title = font(.subheadline, .semibold)
        let time = font(.caption1, .regular)
        let rows = sessions.map {
            ConversationDrawerSizing.Row(title: width($0.title, title), time: width(Self.timeText($0.updatedAt), time))
        }
        let header = width("对话", font(.title2, .bold)) + 24 + symbol("square.and.pencil", font(.title3, .semibold))
        let caption = font(.caption1, .regular)
        let footer = isProcessing ? width("Agent 正在原对话中处理", caption) + symbol("sparkles", caption) + 8 : 0
        return ConversationDrawerSizing.contentWidth(rows: rows, checkmark: symbol("checkmark.circle.fill", font(.body, .regular)), header: header, footer: footer)
    }

    static func timeText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
        .systemFont(ofSize: UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize, weight: weight)
    }

    private func width(_ text: String, _ font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    private func symbol(_ name: String, _ font: UIFont) -> CGFloat {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font))?.size.width ?? font.pointSize
    }
}

/// 占满容器并把子视图靠左放置，宽度取内容所需与上限中的较小者。
struct ConversationDrawerLayout: Layout {
    var contentWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let width = ConversationDrawerSizing.resolve(content: contentWidth, container: bounds.width)
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
    }
}
