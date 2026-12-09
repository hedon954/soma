import Foundation
import SwiftData

enum MovementAssessmentStatus: String, Codable, CaseIterable, Sendable {
    case planning
    case waitingForVideo
    case analyzing
    case completed
    case failed

    var displayLabel: String {
        switch self {
        case .planning: "初始化计划中"
        case .waitingForVideo: "待选发视频"
        case .analyzing: "后台异步分析中"
        case .completed: "评估已完成"
        case .failed: "分析中断 · 可重试"
        }
    }
}

enum MovementAssessmentStepStatus: String, Codable, Equatable, Sendable {
    case pending
    case running
    case completed
    case failed
}

struct MovementAssessmentStep: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var order: Int
    var title: String
    var status: MovementAssessmentStepStatus
    var detail: String
}

struct MovementAssessmentOverviewRef: Codable, Equatable, Sendable {
    var assessmentID: UUID
}

/// ADR 0158：独立异步动作评估聚合根。复用专属 `.workflow` 子 `ConversationSession`
/// 承接多轮拍前问答、视频异步拆解与补拍对比，不在主聊天插入重复气泡。
@Model
final class MovementAssessment {
    var id: UUID
    var dataSpaceRaw: String
    var exerciseID: UUID?
    var exerciseName: String
    var childSessionID: UUID
    var originSessionID: UUID?
    var originMessageID: UUID?
    var statusRaw: String
    var planStepsData: Data
    var latestSummaryText: String
    var skillIDsData: Data
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        dataSpace: DataSpace,
        exerciseID: UUID? = nil,
        exerciseName: String,
        childSessionID: UUID,
        originSessionID: UUID? = nil,
        originMessageID: UUID? = nil,
        status: MovementAssessmentStatus = .planning,
        planSteps: [MovementAssessmentStep] = [],
        latestSummaryText: String = "",
        skillIDs: [String] = [AgentSkill.movementAnalysis.rawValue],
        createdAt: Date = .now,
        updatedAt: Date? = nil
    ) {
        self.id = id
        dataSpaceRaw = dataSpace.rawValue
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.childSessionID = childSessionID
        self.originSessionID = originSessionID
        self.originMessageID = originMessageID
        statusRaw = status.rawValue
        planStepsData = (try? JSONEncoder().encode(planSteps)) ?? Data()
        self.latestSummaryText = latestSummaryText
        skillIDsData = (try? JSONEncoder().encode(skillIDs)) ?? Data()
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    var dataSpace: DataSpace {
        DataSpace(rawValue: dataSpaceRaw) ?? .personal
    }

    var status: MovementAssessmentStatus {
        get { MovementAssessmentStatus(rawValue: statusRaw) ?? .planning }
        set { statusRaw = newValue.rawValue }
    }

    var planSteps: [MovementAssessmentStep] {
        get {
            guard !planStepsData.isEmpty else { return [] }
            return (try? JSONDecoder().decode([MovementAssessmentStep].self, from: planStepsData)) ?? []
        }
        set {
            planStepsData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    var skillIDs: [String] {
        get {
            guard !skillIDsData.isEmpty else { return [] }
            return (try? JSONDecoder().decode([String].self, from: skillIDsData)) ?? []
        }
        set {
            skillIDsData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    var completedStepCount: Int {
        planSteps.count { $0.status == .completed }
    }
}
