import Foundation

/// 保持历史前缀逐字节不变以最大化供应商 Prefix Cache 命中率；
/// 仅在当前轮 user prompt 中对前文有效 canonical 历史已给出的重复样板去重。
enum AgentPromptPrefixDeduplicator {
    static let personaPlaceholder = "沿用本会话前文已提供的教练人格。"
    static let skillsPlaceholder = "沿用本会话前文已提供的 Skill 目录。"
    static let snapshotStartPrefix = "[执行前本机业务快照 observed_at="
    static let snapshotEndMarker = "[/本机业务快照]"
    static let snapshotPlaceholder = "[执行前本机业务快照] 沿用本会话前文最新本机业务快照，当前无变更。"

    struct Result: Equatable, Sendable {
        var persona: String
        var context: String
        var skills: String
    }

    struct SnapshotParts: Equatable, Sendable {
        var prefix: String
        var body: String
        var suffix: String
    }

    private struct PromptSections {
        var persona: String?
        var context: String?
        var skills: String?
    }

    static func deduplicate(
        persona: String,
        context: String,
        skills: String,
        against history: [AgentConversationExchange]
    ) -> Result {
        guard !history.isEmpty else {
            return Result(persona: persona, context: context, skills: skills)
        }

        var lastPersona: String?
        var lastSkills: String?
        var lastSnapshotBody: String?
        var knownSections: [String: String] = [:]

        for (index, exchange) in history.enumerated() {
            let mediaIDs = AgentModelInputBuilder.historicalMediaIDs(for: exchange, at: index)
            guard let canonical = exchange.canonicalMessages,
                  canonical.flatMap(\.mediaIDs) == mediaIDs,
                  let firstUser = canonical.first,
                  firstUser.role == .user
            else {
                continue
            }

            let sections = parseSections(from: firstUser.text)
            if let emittedPersona = sections.persona,
               !emittedPersona.isEmpty,
               emittedPersona != personaPlaceholder
            {
                lastPersona = emittedPersona
            }
            if let emittedSkills = sections.skills,
               !emittedSkills.isEmpty,
               emittedSkills != skillsPlaceholder
            {
                lastSkills = emittedSkills
            }
            if let emittedContext = sections.context,
               let snapshot = extractBusinessSnapshot(from: emittedContext)
            {
                lastSnapshotBody = snapshot.body
                AgentContextSections.absorb(snapshot.body, into: &knownSections)
            }
        }

        let resolvedPersona = (!persona.isEmpty && lastPersona == persona)
            ? personaPlaceholder
            : persona
        let resolvedSkills = (!skills.isEmpty && lastSkills == skills)
            ? skillsPlaceholder
            : skills
        let resolvedContext: String
        if let currentSnapshot = extractBusinessSnapshot(from: context) {
            let replacement: String?
            if let sections = AgentContextSections.parse(currentSnapshot.body) {
                if let delta = AgentContextSections.delta(sections, known: knownSections) {
                    let header = context.range(of: snapshotStartPrefix).flatMap { start in
                        context[start.lowerBound...].firstIndex(of: "\n").map { String(context[start.lowerBound ..< $0]) }
                    } ?? snapshotStartPrefix + "]"
                    replacement = delta == currentSnapshot.body ? nil : "\(header)\n\(delta)\n\(snapshotEndMarker)"
                } else {
                    replacement = snapshotPlaceholder
                }
            } else {
                replacement = lastSnapshotBody == currentSnapshot.body ? snapshotPlaceholder : nil
            }
            resolvedContext = replacement.map {
                [currentSnapshot.prefix, $0, currentSnapshot.suffix].filter { !$0.isEmpty }.joined(separator: "\n")
            } ?? context
        } else {
            resolvedContext = context
        }

        return Result(
            persona: resolvedPersona,
            context: resolvedContext,
            skills: resolvedSkills
        )
    }

    static func formatBusinessSnapshot(
        observedAt: Date,
        body: String
    ) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return """
        \(snapshotStartPrefix)\(observedAt.ISO8601Format())]
        \(trimmed)
        \(snapshotEndMarker)
        """
    }

    static func extractBusinessSnapshot(from context: String) -> SnapshotParts? {
        guard let startRange = context.range(of: snapshotStartPrefix),
              let headerNewline = context[startRange.upperBound...].firstIndex(of: "\n")
        else {
            return nil
        }

        let prefix = context[..<startRange.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let afterHeader = context.index(after: headerNewline)
        let remainder = context[afterHeader...]

        let rawBody: Substring
        let rawSuffix: Substring
        if let endRange = remainder.range(of: snapshotEndMarker) {
            rawBody = remainder[..<endRange.lowerBound]
            rawSuffix = remainder[endRange.upperBound...]
        } else if let legacyTurnContext = remainder.range(of: "\n本次上下文：") {
            rawBody = remainder[..<legacyTurnContext.lowerBound]
            rawSuffix = remainder[legacyTurnContext.lowerBound...]
        } else {
            rawBody = remainder
            rawSuffix = remainder[remainder.endIndex...]
        }

        let body = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        let suffix = rawSuffix.trimmingCharacters(in: .whitespacesAndNewlines)
        return SnapshotParts(prefix: prefix, body: body, suffix: suffix)
    }

    private static func parseSections(from prompt: String) -> PromptSections {
        let personaHeader = "## 用户教练人格\n\n"
        let contextHeader = "\n\n## 可信本机上下文\n\n"
        let skillsHeader = "\n\n## 本轮 Skill\n\n"
        let userInputHeader = "\n\n## 当前用户输入\n\n"

        guard let personaStart = prompt.range(of: personaHeader)?.upperBound,
              let contextMarker = prompt.range(of: contextHeader, range: personaStart ..< prompt.endIndex),
              let skillsMarker = prompt.range(of: skillsHeader, range: contextMarker.upperBound ..< prompt.endIndex),
              let userMarker = prompt.range(of: userInputHeader, range: skillsMarker.upperBound ..< prompt.endIndex)
        else {
            return PromptSections()
        }

        return PromptSections(
            persona: prompt[personaStart ..< contextMarker.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines),
            context: prompt[contextMarker.upperBound ..< skillsMarker.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines),
            skills: prompt[skillsMarker.upperBound ..< userMarker.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
