import Foundation
import SwiftData

@MainActor
extension BodyMassDailyRecordStore {
    static func healthDayEvidence(in context: ModelContext) throws -> [BodyHealthDayEvidence] {
        let source: String? = BodyMassImportIdentity.externalSource
        return try context.fetch(
            FetchDescriptor<BodyEntry>(predicate: #Predicate { $0.externalSource == source })
        )
        .filter { BodyMassImportIdentity.isDayExternalID($0.externalID) }
        .compactMap(\.healthDayEvidence)
    }
}

/// ADR 0163：健康身体日记录只采用 Keep 与 Apple 健康来源，并找出历史上被其他来源占据的日期。
enum BodyHealthSourceAllowlist {
    static func isEligible(name: String, bundleIdentifier: String) -> Bool {
        BodyMassKnownSource.isImportEligible(name: name, bundleIdentifier: bundleIdentifier)
    }

    static func isEligible(_ metric: BodyHealthDayMetricEvidence) -> Bool {
        isEligible(name: metric.sourceName, bundleIdentifier: metric.sourceBundleIdentifier)
    }

    static func ineligibleWinnerDayKeys(
        in evidence: [BodyHealthDayEvidence],
        metric: (BodyHealthDayEvidence) -> BodyHealthDayMetricEvidence?
    ) -> [String] {
        evidence.compactMap { day in
            metric(day).map(isEligible) == false ? day.dayKey : nil
        }
    }
}
