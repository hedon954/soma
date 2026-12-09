import SwiftData
import SwiftUI

/// 主 `.coach` 会话时间线内的动作评估概览卡（ADR 0158）：
/// 直接订阅对应 `MovementAssessment` 记录，后台事件推进时原位刷新状态胶囊、进度条与摘要，
/// 绝不追加重复气泡或打断主聊天滚动。
struct MovementAssessmentOverviewCard: View {
    @Query private var assessments: [MovementAssessment]
    let assessmentID: UUID

    init(assessmentID: UUID) {
        self.assessmentID = assessmentID
        _assessments = Query(filter: #Predicate<MovementAssessment> { $0.id == assessmentID })
    }

    var body: some View {
        if let assessment = assessments.first {
            NavigationLink {
                MovementAssessmentView(assessment: assessment)
            } label: {
                cardContent(for: assessment)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("动作评估：\(assessment.exerciseName)，\(assessment.status.displayLabel)")
        } else {
            HStack(spacing: 10) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .foregroundStyle(.secondary)
                Text("该动作评估已删除")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                AppTheme.cardBackground,
                in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                    .stroke(AppTheme.separator, lineWidth: 0.5)
            }
        }
    }

    private func cardContent(for assessment: MovementAssessment) -> some View {
        let totalSteps = max(assessment.planSteps.count, 1)
        let doneSteps = assessment.completedStepCount
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: statusIcon(assessment.status))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColor(assessment.status))
                    .frame(width: 30, height: 30)
                    .background(AppTheme.insetBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("动作评估 · \(assessment.exerciseName)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .lineLimit(1)
                    Text("独立评估子会话 · 不阻塞主聊天")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(assessment.status.displayLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor(assessment.status))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppTheme.insetBackground, in: Capsule())
            }

            ProgressView(value: Double(doneSteps), total: Double(totalSteps))
                .tint(statusColor(assessment.status))

            if !assessment.latestSummaryText.isEmpty {
                Text(assessment.latestSummaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack {
                Text("进度 \(doneSteps)/\(totalSteps) 步")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Label(actionLabel(for: assessment.status), systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
            }
        }
        .padding(14)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(AppTheme.separator, lineWidth: 0.5)
        }
    }

    private func statusIcon(_ status: MovementAssessmentStatus) -> String {
        switch status {
        case .planning: "list.bullet.clipboard"
        case .waitingForVideo: "video.badge.plus"
        case .analyzing: "waveform.path.ecg"
        case .completed: "checkmark.seal.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private func statusColor(_ status: MovementAssessmentStatus) -> Color {
        switch status {
        case .planning, .waitingForVideo: AppTheme.trainingAccent
        case .analyzing: AppTheme.tint
        case .completed: AppTheme.success
        case .failed: AppTheme.warning
        }
    }

    private func actionLabel(for status: MovementAssessmentStatus) -> String {
        switch status {
        case .planning: "查看计划"
        case .waitingForVideo: "去拍片 / 问机位"
        case .analyzing: "查看进度"
        case .completed: "查看报告 / 补拍对比"
        case .failed: "查看并重试"
        }
    }
}
