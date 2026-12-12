import SwiftUI

struct InputSuggestionItem: Identifiable, Equatable {
    let id: String
    let title: String
    var detail: String?
    var icon: String?
    var iconColor: Color?

    init(
        id: String,
        title: String,
        detail: String? = nil,
        icon: String? = nil,
        iconColor: Color? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.icon = icon
        self.iconColor = iconColor
    }
}

enum InputSuggestionPagination {
    static let defaultPageSize = 30

    static func initialCount(total: Int, pageSize: Int?) -> Int {
        guard total > 0 else { return 0 }
        guard let pageSize, pageSize > 0 else { return total }
        return min(total, pageSize)
    }

    static func nextCount(current: Int, total: Int, pageSize: Int?) -> Int {
        guard total > 0 else { return 0 }
        guard let pageSize, pageSize > 0 else { return total }
        let baseline = max(current, 0)
        return min(total, baseline + pageSize)
    }
}

/// ADR 0046 / ADR 0161：「输入历史」式候选。挨着输入框的纵向列表，一次点击写入值。
/// LLM 模型建议与聊天动作/标品建议共用这一形态，超过 `scrollAfter` 条时以
/// `LazyVStack` 内部上下滚动，支持按 `pageSize` 增量追加（默认每次 30 条）兜底超长命中列表。
struct InputSuggestionList: View {
    let items: [InputSuggestionItem]
    var selectionHint: String?
    /// 候选多于这个条数时列表自身滚动，露出的下一行既是提示也是入口；
    /// `nil` 表示全部平铺。
    var scrollAfter: Int?
    /// 非空时在内部滚动列表中按该批大小增量挂载，滑到底自动追加下一批；
    /// `nil` 表示不分页。
    var pageSize: Int?
    let onSelect: (InputSuggestionItem) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var compactRowHeight: CGFloat = 38
    @ScaledMetric(relativeTo: .subheadline) private var detailedRowHeight: CGFloat = 52
    @State private var visibleLimit: Int

    init(
        items: [InputSuggestionItem],
        selectionHint: String? = nil,
        scrollAfter: Int? = nil,
        pageSize: Int? = nil,
        onSelect: @escaping (InputSuggestionItem) -> Void
    ) {
        self.items = items
        self.selectionHint = selectionHint
        self.scrollAfter = scrollAfter
        self.pageSize = pageSize
        self.onSelect = onSelect
        _visibleLimit = State(
            initialValue: InputSuggestionPagination.initialCount(
                total: items.count,
                pageSize: pageSize
            )
        )
    }

    var body: some View {
        if !items.isEmpty {
            content
                .background(
                    AppTheme.cardBackground,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(AppTheme.separator, lineWidth: 0.5)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let scrollAfter, items.count > scrollAfter {
            let displayed = displayedItems
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        rows(for: displayed)
                        if let pageSize, pageSize > 0, displayed.count < items.count {
                            loadMoreRow(
                                remaining: items.count - displayed.count,
                                pageSize: pageSize
                            )
                        }
                    }
                }
                .scrollIndicators(.visible)
                .frame(height: scrollViewportHeight(for: scrollAfter))
                .onChange(of: scrollResetKey) {
                    visibleLimit = InputSuggestionPagination.initialCount(
                        total: items.count,
                        pageSize: pageSize
                    )
                    if let firstID = items.first?.id {
                        proxy.scrollTo(firstID, anchor: .top)
                    }
                }
            }
        } else {
            VStack(spacing: 0) {
                rows(for: items)
            }
        }
    }

    private var displayedItems: [InputSuggestionItem] {
        guard let pageSize, pageSize > 0 else { return items }
        let limit = visibleLimit > 0 ? visibleLimit : pageSize
        guard items.count > limit else { return items }
        return Array(items.prefix(limit))
    }

    private var scrollResetKey: String {
        "\(items.first?.id ?? "")|\(items.last?.id ?? "")|\(items.count)"
    }

    private func scrollViewportHeight(for visibleRows: Int) -> CGFloat {
        let hasDetails = items.prefix(visibleRows + 1).contains {
            $0.detail?.isEmpty == false
        }
        if !hasDetails {
            return compactRowHeight * CGFloat(visibleRows)
        }
        // 带副标题的两行候选保留约 4.5 行高度，底部露出一截下一行作为可滚动提示，
        // 同时在大字号模式下收紧上限以免挤占键盘上方对话视野。
        let visibleCount = max(CGFloat(visibleRows) - 0.5, 1.5)
        let idealHeight = detailedRowHeight * visibleCount
        let maximumHeight: CGFloat = dynamicTypeSize.isAccessibilitySize ? 260 : 240
        return min(idealHeight, maximumHeight)
    }

    private func rows(for visibleItems: [InputSuggestionItem]) -> some View {
        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
            VStack(spacing: 0) {
                if index > 0 {
                    Divider().padding(.leading, item.icon == nil ? 12 : 38)
                }
                Button {
                    onSelect(item)
                } label: {
                    row(item)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    [item.title, item.detail]
                        .compactMap { $0 }
                        .joined(separator: "，")
                )
                .accessibilityHint(selectionHint ?? "填入输入框")
            }
            .id(item.id)
        }
    }

    private func loadMoreRow(remaining: Int, pageSize: Int) -> some View {
        VStack(spacing: 0) {
            Divider().padding(.leading, 12)
            Button {
                loadNextPage(pageSize: pageSize)
            } label: {
                Text("继续加载（还有 \(remaining) 项）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onAppear {
                loadNextPage(pageSize: pageSize)
            }
        }
    }

    private func loadNextPage(pageSize: Int) {
        visibleLimit = InputSuggestionPagination.nextCount(
            current: visibleLimit,
            total: items.count,
            pageSize: pageSize
        )
    }

    private func row(_ item: InputSuggestionItem) -> some View {
        HStack(spacing: 8) {
            if let icon = item.icon {
                Image(systemName: icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(item.iconColor ?? AppTheme.tint)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .lineLimit(1)
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.left")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}
