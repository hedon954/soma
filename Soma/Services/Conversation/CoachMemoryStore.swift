import Foundation
import SwiftData

enum CoachMemoryError: PresentableDomainError, Equatable {
    case empty(CoachMemoryPolicy.Field)
    case tooLong(CoachMemoryPolicy.Field)
    case duplicate(Int64)

    var errorDescription: String? {
        switch self {
        case let .empty(field): "\(field.title)不能为空。"
        case let .tooLong(field): "\(field.title)最多 \(field.limit) 个字。"
        case .duplicate: "已有相同主题的记忆。"
        }
    }
}

enum CoachMemoryLinkedRecord {
    case workout(WorkoutEntry)
    case meal(MealEntry)
    case body(BodyEntry)
    case exercise(ExerciseDefinition)
}

@MainActor
enum CoachMemoryStore {
    static let directoryName = "教练记忆"

    static func all(in context: ModelContext) -> [CoachMemory] {
        (try? context.fetch(FetchDescriptor<CoachMemory>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
    }

    static func memory(_ id: Int64, in context: ModelContext) -> CoachMemory? {
        var descriptor = FetchDescriptor<CoachMemory>(predicate: #Predicate { $0.businessID == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    static func directory(in context: ModelContext) -> String {
        CoachMemoryPolicy.directory(all(in: context).compactMap { memory in
            memory.businessID.map { ($0, memory.topic, memory.usage) }
        })
    }

    static func validated(_ text: String, _ field: CoachMemoryPolicy.Field) throws -> String {
        let value = CoachMemoryPolicy.clean(text)
        guard !value.isEmpty else { throw CoachMemoryError.empty(field) }
        guard value.count <= field.limit else { throw CoachMemoryError.tooLong(field) }
        return value
    }

    /// `existing` 为空时新建。校验失败不改动任何数据。
    @discardableResult
    static func save(
        _ existing: CoachMemory?,
        topic: String,
        usage: String,
        conclusion: String,
        evidence: CoachMemoryEvidence? = nil,
        now: Date = .now,
        in context: ModelContext
    ) throws -> CoachMemory {
        let topic = try validated(topic, .topic)
        let usage = try validated(usage, .usage)
        let conclusion = try validated(conclusion, .conclusion)
        let key = CoachMemoryPolicy.topicKey(topic)
        if let clash = all(in: context).first(where: { $0.id != existing?.id && CoachMemoryPolicy.topicKey($0.topic) == key }) {
            throw CoachMemoryError.duplicate(clash.businessID ?? 0)
        }
        let memory = existing ?? CoachMemory(topic: topic, usage: usage, conclusion: conclusion, now: now)
        if existing == nil {
            context.insert(memory)
        }
        memory.topic = topic
        memory.usage = usage
        memory.conclusion = conclusion
        memory.updatedAt = now
        if let evidence {
            memory.evidence = CoachMemoryPolicy.appending(evidence, to: memory.evidence)
        }
        do {
            try BusinessIDAllocator.assign(memory, namespace: "coach_memory", in: context)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return memory
    }

    static func delete(_ memory: CoachMemory, in context: ModelContext) throws {
        context.delete(memory)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    static func linkedRecord(_ type: CoachMemoryRecordType, id: Int64, in context: ModelContext) -> CoachMemoryLinkedRecord? {
        switch type {
        case .workout: ConversationRecorder.workout(businessID: id, in: context).map(CoachMemoryLinkedRecord.workout)
        case .meal: ConversationRecorder.meal(businessID: id, in: context).map(CoachMemoryLinkedRecord.meal)
        case .body: ConversationRecorder.bodyEntry(businessID: id, in: context).flatMap { $0.isHealthImported ? nil : .body($0) }
        case .exercise: (try? ExerciseLibraryStore.definition(businessID: id, in: context)).map(CoachMemoryLinkedRecord.exercise)
        }
    }
}
