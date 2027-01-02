import Foundation
import SwiftData

struct CoachMemoryDTO: Codable, Equatable, Sendable {
    var id: UUID
    var businessID: Int64?
    var kindRaw: String
    var topic: String
    var usage: String
    var conclusion: String
    var evidence: [CoachMemoryEvidence]
    var createdAt: Date
    var updatedAt: Date

    init(_ model: CoachMemory) {
        id = model.id
        businessID = model.businessID
        kindRaw = model.kindRaw
        topic = model.topic
        usage = model.usage
        conclusion = model.conclusion
        evidence = model.evidence
        createdAt = model.createdAt
        updatedAt = model.updatedAt
    }

    func makeModel() -> CoachMemory {
        let model = CoachMemory(id: id, topic: topic, usage: usage, conclusion: conclusion, evidence: evidence, now: createdAt)
        model.businessID = businessID
        model.kindRaw = kindRaw
        model.updatedAt = updatedAt
        return model
    }
}

extension PersonalDataSnapshot {
    var coachModelCount: Int {
        coachMemories?.count ?? 0
    }

    mutating func captureCoachModels(from context: ModelContext) throws {
        let memories = try context.fetch(FetchDescriptor<CoachMemory>()).map(CoachMemoryDTO.init)
        coachMemories = memories.isEmpty ? nil : memories
    }

    func insertCoachModels(in context: ModelContext) {
        coachMemories?.forEach { context.insert($0.makeModel()) }
    }
}
