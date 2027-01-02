import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    static func getMemories(_ arguments: AgentToolArguments, in context: ModelContext) -> AgentToolResult {
        let ids = arguments.memoryIDs ?? []
        let query = CoachMemoryPolicy.clean(arguments.query ?? "")
        let includesEvidence = arguments.includeEvidence ?? false
        guard ids.isEmpty != query.isEmpty, ids.count <= 5 else {
            return .failure("memory_ids（最多 5 个）和 query 二选一。", code: "invalid_argument", field: "memory_ids")
        }
        if !ids.isEmpty {
            let found = ids.compactMap { CoachMemoryStore.memory($0, in: context) }
            guard !found.isEmpty else { return missingMemory }
            return .success("读取了 \(found.count) 条记忆。", data: .object(["items": .array(found.map { .object(memoryJSON($0, evidence: includesEvidence)) })]))
        }
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let found = CoachMemoryStore.all(in: context).filter { memory in
            let text = [memory.topic, memory.usage, memory.conclusion].joined(separator: " ")
            return terms.contains { text.localizedCaseInsensitiveContains($0) }
        }
        return pagedResult(found.map { memoryJSON($0, evidence: includesEvidence) }, noun: "记忆", arguments: arguments, limit: 10)
    }

    static func saveMemory(_ arguments: AgentToolArguments, source: TypedAgentToolSource, in context: ModelContext) -> AgentToolResult {
        var existing: CoachMemory?
        if let id = arguments.memoryID {
            guard let found = CoachMemoryStore.memory(id, in: context) else { return missingMemory }
            existing = found
        }
        func text(_ value: String?) -> String {
            String(CoachMemoryPolicy.clean(value ?? "").prefix(CoachMemoryPolicy.evidenceTextLimit))
        }
        let quote = text(arguments.userQuote)
        let corrected = text(arguments.correctedResult)
        guard !quote.isEmpty, !corrected.isEmpty else {
            return .failure("需要 user_quote 和 corrected_result 作为依据。", code: "invalid_argument", field: quote.isEmpty ? "user_quote" : "corrected_result")
        }
        var recordType: CoachMemoryRecordType?
        if arguments.recordType != nil || arguments.recordID != nil {
            guard let type = arguments.recordType.flatMap(CoachMemoryRecordType.init(rawValue:)), let id = arguments.recordID else {
                return .failure("record_type 和 record_id 需要一起提供。", code: "invalid_argument", field: "record_type")
            }
            guard CoachMemoryStore.linkedRecord(type, id: id, in: context) != nil else {
                return .failure("引用的记录不存在，请核对或省略引用。", code: "not_found", field: "record_id")
            }
            recordType = type
        }
        let rootTurn = source.turnID.map { turnID in
            let continuation = AgentTurnContinuationBuilder.job(turnID: turnID, in: context)?.continuation
            return continuation?.isExplicit == true ? continuation?.rootTurnID ?? turnID : turnID
        }
        let evidence = CoachMemoryEvidence(
            userQuote: quote, previousUnderstanding: text(arguments.previousUnderstanding), correctedResult: corrected,
            recordedAt: .now, sourceTurnID: rootTurn, sourceSessionID: source.sessionID,
            recordType: recordType, recordID: recordType == nil ? nil : arguments.recordID
        )
        do {
            let memory = try CoachMemoryStore.save(
                existing, topic: arguments.topic ?? existing?.topic ?? "", usage: arguments.whenToUse ?? existing?.usage ?? "",
                conclusion: arguments.conclusion ?? existing?.conclusion ?? "", evidence: evidence, in: context
            )
            return .success(
                "已\(existing == nil ? "记住" : "更新记忆")：\(memory.topic)。",
                data: .object(["memory_id": businessIDValue(memory.businessID), "created": .bool(existing == nil)])
            )
        } catch let CoachMemoryError.duplicate(id) {
            var result = AgentToolResult.failure("已有相同主题的记忆 memory_id=\(id)，请带上该 ID 更新。", code: "memory_exists", field: "memory_id")
            result.data = .object(["memory_id": businessIDValue(id)])
            return result
        } catch let error as CoachMemoryError {
            let field: CoachMemoryPolicy.Field? = switch error {
            case let .empty(field), let .tooLong(field): field
            case .duplicate: nil
            }
            return .failure(error.localizedDescription, code: "invalid_argument", field: field?.rawValue)
        } catch {
            return .failure("记忆未保存，请重试。", code: "save_failed")
        }
    }

    static func deleteMemory(_ arguments: AgentToolArguments, in context: ModelContext) -> AgentToolResult {
        guard let id = arguments.memoryID, let memory = CoachMemoryStore.memory(id, in: context) else { return missingMemory }
        let topic = memory.topic
        do {
            try CoachMemoryStore.delete(memory, in: context)
            return .success("已忘掉：\(topic)。")
        } catch {
            return .failure("记忆未删除，请重试。", code: "save_failed")
        }
    }

    private static var missingMemory: AgentToolResult {
        .failure("没有找到这条记忆。", code: "not_found", field: "memory_id")
    }

    private static func memoryJSON(_ memory: CoachMemory, evidence: Bool) -> [String: AgentJSONValue] {
        var json: [String: AgentJSONValue] = [
            "memory_id": businessIDValue(memory.businessID),
            "topic": .string(memory.topic),
            "when_to_use": .string(memory.usage),
            "conclusion": .string(memory.conclusion),
            "updated_at": .string(AgentTimestamp.string(memory.updatedAt))
        ]
        if evidence {
            json["evidence"] = .array(memory.evidence.reversed().map { item in
                var row: [String: AgentJSONValue] = [
                    "user_quote": .string(item.userQuote),
                    "previous_understanding": .string(item.previousUnderstanding),
                    "corrected_result": .string(item.correctedResult),
                    "recorded_at": .string(AgentTimestamp.string(item.recordedAt))
                ]
                if let type = item.recordType, let id = item.recordID {
                    row["record_type"] = .string(type.rawValue)
                    row["record_id"] = businessIDValue(id)
                }
                return .object(row)
            })
        }
        return json
    }
}
