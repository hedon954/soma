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
        (coachMemories?.count ?? 0) + (trainingDayIndexes?.count ?? 0) + (trainingArrangements?.count ?? 0)
    }

    mutating func captureCoachModels(from context: ModelContext) throws {
        let memories = try context.fetch(FetchDescriptor<CoachMemory>()).map(CoachMemoryDTO.init)
        coachMemories = memories.isEmpty ? nil : memories
        let indexes = try context.fetch(FetchDescriptor<TrainingDayIndex>()).map(TrainingDayIndexDTO.init)
        trainingDayIndexes = indexes.isEmpty ? nil : indexes
        let arrangements = try context.fetch(FetchDescriptor<TrainingArrangement>()).map(TrainingArrangementDTO.init)
        trainingArrangements = arrangements.isEmpty ? nil : arrangements
    }

    func insertCoachModels(in context: ModelContext) {
        coachMemories?.forEach { context.insert($0.makeModel()) }
        trainingDayIndexes?.forEach { context.insert($0.makeModel()) }
        trainingArrangements?.forEach { context.insert($0.makeModel()) }
    }
}

struct TrainingDayIndexDTO: Codable, Equatable, Sendable {
    var dayKey: String
    var summary: String
    var nature: TrainingDayNature
    var tags: [TrainingDayTag]
    var primaryTag: String
    var nextCandidates: [String]
    var manualFields: String
    var inputFingerprint: String
    var generatedAt: Date?
    var status: TrainingDayIndexStatus

    init(_ model: TrainingDayIndex) {
        let content = model.content
        dayKey = model.dayKey
        summary = content.summary
        nature = content.nature
        tags = content.tags
        primaryTag = content.primaryTag
        nextCandidates = content.nextCandidates
        manualFields = model.manualFieldsRaw
        inputFingerprint = model.inputFingerprint
        generatedAt = model.generatedAt
        status = model.status
    }

    func makeModel() -> TrainingDayIndex {
        let model = TrainingDayIndex(dayKey: dayKey, status: status)
        model.content = TrainingDayContent(summary: summary, nature: nature, tags: tags, primaryTag: primaryTag, nextCandidates: nextCandidates)
        model.manualFieldsRaw = manualFields
        model.inputFingerprint = inputFingerprint
        model.generatedAt = generatedAt
        return model
    }
}

struct TrainingArrangementDTO: Codable, Equatable, Sendable {
    var id: UUID
    var businessID: Int64?
    var content: String
    var startDay: String
    var endDay: String
    var nature: TrainingDayNature?
    var sourceTurnID: UUID?
    var createdAt: Date
    var dayType: String?
    var isInferred: Bool?

    init(_ model: TrainingArrangement) {
        id = model.id
        businessID = model.businessID
        content = model.content
        startDay = model.startDay
        endDay = model.endDay
        nature = model.nature
        sourceTurnID = model.sourceTurnID
        createdAt = model.createdAt
        dayType = model.dayType
        isInferred = model.isInferred
    }

    func makeModel() -> TrainingArrangement {
        let model = TrainingArrangement(id: id, content: content, startDay: startDay, endDay: endDay, nature: nature, sourceTurnID: sourceTurnID, createdAt: createdAt)
        model.businessID = businessID
        model.dayType = dayType
        model.isInferred = isInferred
        return model
    }
}
