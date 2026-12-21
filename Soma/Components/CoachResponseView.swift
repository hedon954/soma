import SwiftUI

final class CoachCompletedTextRender: NSObject {
    struct LayoutKey: Hashable {
        let widthInPixels: Int
        let contentSizeCategory: String
    }

    let attributedText: NSAttributedString
    private var measuredHeights: [LayoutKey: CGFloat] = [:]

    init(_ value: NSAttributedString) {
        attributedText = value
    }

    func measuredHeight(
        width: CGFloat,
        scale: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> CGFloat? {
        measuredHeights[layoutKey(
            width: width,
            scale: scale,
            contentSizeCategory: contentSizeCategory
        )]
    }

    func storeMeasuredHeight(
        _ height: CGFloat,
        width: CGFloat,
        scale: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) {
        measuredHeights[layoutKey(
            width: width,
            scale: scale,
            contentSizeCategory: contentSizeCategory
        )] = height
    }

    private func layoutKey(
        width: CGFloat,
        scale: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> LayoutKey {
        LayoutKey(
            widthInPixels: Int((width * scale).rounded()),
            contentSizeCategory: contentSizeCategory.rawValue
        )
    }
}

private final class CoachAttributedTextBox: NSObject {
    let value: AttributedString

    init(_ value: AttributedString) {
        self.value = value
    }
}

struct CoachTextRenderPreparation: Sendable {
    let document: CoachResponseDocument
    let attributedTexts: [String: AttributedString]

    static func make(for markdown: String) throws -> CoachTextRenderPreparation {
        let document = CoachResponseDocument.parse(markdown)
        var attributedTexts: [String: AttributedString] = [:]
        for content in document.inlineMarkdownContents {
            try Task.checkCancellation()
            attributedTexts[content] = (
                try? AttributedString(
                    markdown: content,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                )
            ) ?? AttributedString(content)
        }
        return CoachTextRenderPreparation(
            document: document,
            attributedTexts: attributedTexts
        )
    }
}

/// 完成态聊天正文不会随 Tab 切换变化。缓存纯值解析结果，避免重新显示 Coach 时
/// 再次拆整份 Markdown、并为每个段落重建内联 AttributedString。
@MainActor
enum CoachTextRenderCache {
    private static let completedTexts: NSCache<NSString, CoachCompletedTextRender> = {
        let cache = NSCache<NSString, CoachCompletedTextRender>()
        cache.countLimit = 256
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    private static let attributedTexts: NSCache<NSString, CoachAttributedTextBox> = {
        let cache = NSCache<NSString, CoachAttributedTextBox>()
        cache.countLimit = 512
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    static func completedText(for markdown: String) -> CoachCompletedTextRender? {
        let key = markdown as NSString
        return completedTexts.object(forKey: key)
    }

    static func cacheAttributedTexts(from preparation: CoachTextRenderPreparation) {
        for (content, value) in preparation.attributedTexts {
            attributedTexts.setObject(
                CoachAttributedTextBox(value),
                forKey: content as NSString,
                cost: content.utf8.count
            )
        }
    }

    @discardableResult
    static func store(
        _ preparation: CoachTextRenderPreparation,
        for markdown: String
    ) -> CoachCompletedTextRender {
        let key = markdown as NSString
        cacheAttributedTexts(from: preparation)
        let completedText = CoachCompletedTextRender(
            CoachCompletedResponseTextBuilder.make(from: preparation)
        )
        completedTexts.setObject(
            completedText,
            forKey: key,
            cost: markdown.utf8.count
        )
        return completedText
    }

    static func attributedText(for content: String) -> AttributedString {
        let key = content as NSString
        if let cached = attributedTexts.object(forKey: key) {
            return cached.value
        }
        let value = (
            try? AttributedString(
                markdown: content,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
        ) ?? AttributedString(content)
        attributedTexts.setObject(
            CoachAttributedTextBox(value),
            forKey: key,
            cost: content.utf8.count
        )
        return value
    }

    static func removeAll() {
        completedTexts.removeAllObjects()
        attributedTexts.removeAllObjects()
    }
}

/// AI 只输出普通 Markdown；本地把有限的标题、段落、分隔线、列表和表格映射成原生布局。
/// 未识别内容仍按正文显示，模型不能注入任意 SwiftUI 组件。
struct CoachResponseView: View {
    let markdown: String
    @State private var completedText: CoachCompletedTextRender?
    @State private var completedTableDocument: CoachResponseDocument?

    init(_ markdown: String) {
        self.markdown = markdown
        _completedText = State(initialValue: CoachTextRenderCache.completedText(for: markdown))
    }

    var body: some View {
        Group {
            if let completedTableDocument {
                CoachResponseBlocksView(document: completedTableDocument)
                    .fixedSize(horizontal: false, vertical: true)
                    .onAppear {
                        AppPerformance.event(
                            .agentCompletedRender,
                            detail: "phase=table-layout-visible"
                        )
                    }
            } else if let completedText {
                CompletedChatTextView(render: completedText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("coach-completed-agent-markdown")
                    .onAppear {
                        AppPerformance.event(
                            .agentCompletedRender,
                            detail: "phase=single-semantic-text-visible"
                        )
                    }
            } else {
                IncrementalChatTextView(chunks: [
                    LiveAgentTextChunk(id: 0, text: markdown)
                ])
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(markdown)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .accessibilityIdentifier("coach-completed-agent-text")
        .accessibilityValue(
            completedText == nil && completedTableDocument == nil
                ? "正文准备中"
                : "Markdown 已就绪"
        )
        .task(id: markdown) {
            await prepareText()
        }
    }

    @MainActor
    private func prepareText() async {
        if markdown.contains("|"), CoachResponseDocument.parse(markdown).containsTable {
            let interval = AppPerformance.begin(
                .agentMarkdownParse,
                detail: "phase=background-parse,bytes=\(markdown.utf8.count)"
            )
            let source = markdown
            let worker = Task.detached(priority: .userInitiated) {
                try CoachTextRenderPreparation.make(for: source)
            }
            do {
                let preparation = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { throw CancellationError() }
                CoachTextRenderCache.cacheAttributedTexts(from: preparation)
                completedTableDocument = preparation.document
                completedText = nil
                AppPerformance.end(interval, detail: "phase=background-parse,result=ready")
            } catch {
                worker.cancel()
                AppPerformance.end(interval, detail: "phase=background-parse,result=cancelled")
            }
            return
        }
        if let cached = CoachTextRenderCache.completedText(for: markdown) {
            if completedText !== cached {
                completedText = cached
            }
            return
        }
        let interval = AppPerformance.begin(
            .agentMarkdownParse,
            detail: "phase=background-parse,bytes=\(markdown.utf8.count)"
        )
        let source = markdown
        let worker = Task.detached(priority: .userInitiated) {
            try CoachTextRenderPreparation.make(for: source)
        }
        do {
            let preparation = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { throw CancellationError() }
            completedText = CoachTextRenderCache.store(
                preparation,
                for: markdown
            )
            AppPerformance.end(interval, detail: "phase=background-parse,result=ready")
        } catch {
            worker.cancel()
            AppPerformance.end(interval, detail: "phase=background-parse,result=cancelled")
        }
    }
}

@MainActor
enum CoachCompletedResponseTextBuilder {
    static func make(
        from preparation: CoachTextRenderPreparation
    ) -> NSAttributedString {
        let output = NSMutableAttributedString()

        for (index, block) in preparation.document.blocks.enumerated() {
            if index > 0 {
                output.append(spacer())
            }
            switch block {
            case let .heading(level, text):
                if index > 0 {
                    output.append(divider())
                    output.append(NSAttributedString(string: "\n"))
                }
                output.append(heading(text, level: level))
            case let .paragraph(text):
                output.append(inline(text, from: preparation))
            case let .unorderedList(items):
                appendList(items, ordered: false, preparation: preparation, to: output)
            case let .orderedList(items):
                appendList(items, ordered: true, preparation: preparation, to: output)
            case .divider:
                output.append(divider())
            case let .table(headers, rows):
                output.append(tableFallback(headers: headers, rows: rows, preparation: preparation))
            }
        }

        return output
    }

    private static func inline(
        _ content: String,
        from preparation: CoachTextRenderPreparation
    ) -> NSAttributedString {
        let parsed = preparation.attributedTexts[content] ?? AttributedString(content)
        let result = NSMutableAttributedString(
            attributedString: MarkdownAttributedStringBuilder.attributedString(
                fromInline: parsed,
                textStyle: .subheadline,
                weight: .light
            )
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        result.addAttribute(
            .paragraphStyle,
            value: paragraph,
            range: NSRange(location: 0, length: result.length)
        )
        return result
    }

    private static func heading(_ text: String, level: Int) -> NSAttributedString {
        let style: UIFont.TextStyle = level == 1 ? .title3 : .headline
        let preferred = UIFont.preferredFont(forTextStyle: style)
        let font = UIFont.systemFont(ofSize: preferred.pointSize, weight: .medium)
        return NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: UIColor.label
        ])
    }

    private static func appendList(
        _ items: [String],
        ordered: Bool,
        preparation: CoachTextRenderPreparation,
        to output: NSMutableAttributedString
    ) {
        let listStart = output.length
        for (index, item) in items.enumerated() {
            if index > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
            let prefix = ordered ? "\(index + 1).\t" : "•\t"
            let preferred = UIFont.preferredFont(forTextStyle: .subheadline)
            let font = UIFont.systemFont(ofSize: preferred.pointSize, weight: .regular)
            output.append(NSAttributedString(string: prefix, attributes: [
                .font: font,
                .foregroundColor: UIColor.secondaryLabel
            ]))
            output.append(inline(item, from: preparation))
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 22)]
        paragraph.defaultTabInterval = 22
        paragraph.headIndent = 22
        paragraph.firstLineHeadIndent = 0
        output.addAttribute(
            .paragraphStyle,
            value: paragraph,
            range: NSRange(
                location: listStart,
                length: output.length - listStart
            )
        )
    }

    private static func tableFallback(
        headers: [String],
        rows: [[String]],
        preparation: CoachTextRenderPreparation
    ) -> NSAttributedString {
        let lines = ([headers] + rows).map { $0.joined(separator: "  ") }
        let output = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
            output.append(inline(line, from: preparation))
        }
        return output
    }

    private static func spacer() -> NSAttributedString {
        NSAttributedString(string: "\n\n", attributes: [
            .font: UIFont.preferredFont(forTextStyle: .subheadline)
        ])
    }

    private static func divider() -> NSAttributedString {
        NSAttributedString(string: "────────────────────────", attributes: [
            .font: UIFont.preferredFont(forTextStyle: .caption1),
            .foregroundColor: UIColor.separator
        ])
    }
}
