import Foundation

enum CoachResponseBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case unorderedList([String])
    case orderedList([String])
    case divider
    case table(headers: [String], rows: [[String]])
}

struct CoachResponseDocument: Equatable, Sendable {
    var blocks: [CoachResponseBlock]

    var containsTable: Bool {
        blocks.contains { block in
            if case .table = block {
                return true
            }
            return false
        }
    }

    var inlineMarkdownContents: [String] {
        var seen: Set<String> = []
        return blocks.flatMap { block -> [String] in
            switch block {
            case let .paragraph(text):
                [text]
            case let .unorderedList(items), let .orderedList(items):
                items
            case let .table(headers, rows):
                headers + rows.flatMap { $0 }
            case .heading, .divider:
                []
            }
        }.filter { seen.insert($0).inserted }
    }

    static func parse(_ markdown: String) -> CoachResponseDocument {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [CoachResponseBlock] = []
        var paragraph: [String] = []
        var listKind: ListKind?
        var listItems: [String] = []
        var index = 0

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph = []
        }

        func flushList() {
            guard let resolvedKind = listKind, !listItems.isEmpty else { return }
            blocks.append(
                resolvedKind == .ordered
                    ? .orderedList(listItems)
                    : .unorderedList(listItems)
            )
            listItems = []
            listKind = nil
        }

        while index < lines.count {
            let rawLine = lines[index]
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
                flushList()
                index += 1
                continue
            }

            if let table = table(startingAt: index, lines: lines) {
                flushParagraph()
                flushList()
                blocks.append(.table(headers: table.headers, rows: table.rows))
                index = table.nextIndex
                continue
            }

            if Self.isDivider(line) {
                flushParagraph()
                flushList()
                blocks.append(.divider)
                index += 1
                continue
            }

            if let heading = Self.heading(in: line) {
                flushParagraph()
                flushList()
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if let item = Self.listItem(in: line) {
                flushParagraph()
                if let listKind, listKind != item.kind {
                    flushList()
                }
                listKind = item.kind
                listItems.append(item.text)
                index += 1
                continue
            }

            if listKind != nil, rawLine.first?.isWhitespace == true,
               !listItems.isEmpty
            {
                listItems[listItems.count - 1] += " " + line
                index += 1
                continue
            }

            flushList()
            paragraph.append(line)
            index += 1
        }

        flushParagraph()
        flushList()
        return CoachResponseDocument(blocks: blocks)
    }

    private enum ListKind {
        case ordered, unordered
    }

    private static func table(
        startingAt index: Int,
        lines: [String]
    ) -> (headers: [String], rows: [[String]], nextIndex: Int)? {
        let headerLine = lines[index].trimmingCharacters(in: .whitespaces)
        guard let headers = tableCells(in: headerLine), headers.count >= 2 else {
            return nil
        }
        let separatorIndex = index + 1
        guard separatorIndex < lines.count else { return nil }
        let separatorLine = lines[separatorIndex].trimmingCharacters(in: .whitespaces)
        guard isTableSeparator(separatorLine, columnCount: headers.count) else {
            return nil
        }

        var rows: [[String]] = []
        var cursor = separatorIndex + 1
        while cursor < lines.count {
            let rowLine = lines[cursor].trimmingCharacters(in: .whitespaces)
            if rowLine.isEmpty {
                break
            }
            guard let cells = tableCells(in: rowLine), cells.count == headers.count else {
                break
            }
            rows.append(cells)
            cursor += 1
        }
        return (headers, rows, cursor)
    }

    private static func tableCells(in line: String) -> [String]? {
        guard line.contains("|") else { return nil }
        var content = line
        if content.hasPrefix("|") {
            content.removeFirst()
        }
        if content.hasSuffix("|") {
            content.removeLast()
        }
        let cells = content
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return cells.count >= 2 ? cells : nil
    }

    private static func isTableSeparator(_ line: String, columnCount: Int) -> Bool {
        guard let cells = tableCells(in: line), cells.count == columnCount else {
            return false
        }
        return cells.allSatisfy { cell in
            let compact = cell.replacingOccurrences(of: " ", with: "")
            guard compact.count >= 3 else { return false }
            let dashes = compact.drop { $0 == ":" }.dropLast(compact.hasSuffix(":") ? 1 : 0)
            return !dashes.isEmpty && dashes.allSatisfy { $0 == "-" }
        }
    }

    private static func isDivider(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        return compact == "---" || compact == "***" || compact == "___"
    }

    private static func heading(in line: String) -> (level: Int, text: String)? {
        let markerCount = line.prefix { $0 == "#" }.count
        guard (1 ... 3).contains(markerCount) else { return nil }
        let markerEnd = line.index(line.startIndex, offsetBy: markerCount)
        guard markerEnd < line.endIndex, line[markerEnd].isWhitespace else {
            return nil
        }
        let text = line[markerEnd...]
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (markerCount, text)
    }

    private static func listItem(
        in line: String
    ) -> (kind: ListKind, text: String)? {
        for prefix in ["- ", "* ", "+ ", "• "] where line.hasPrefix(prefix) {
            let text = String(line.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : (.unordered, text)
        }

        guard let dot = line.firstIndex(of: ".") else { return nil }
        let number = line[..<dot]
        guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
        let afterDot = line.index(after: dot)
        guard afterDot < line.endIndex, line[afterDot].isWhitespace else {
            return nil
        }
        let text = line[afterDot...].trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (.ordered, text)
    }
}
