import SwiftData
import SwiftUI

struct MealSkipEventCardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(ConversationSessionController.self) private var conversationSessions
    @Query private var energyEntries: [EnergyContextEntry]
    @Query private var meals: [MealEntry]
    let message: CoachMessage
    let event: MealSkipTimelineEvent
    @State private var errorMessage: String?

    init(message: CoachMessage, event: MealSkipTimelineEvent) {
        self.message = message
        self.event = event
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: event.businessDay)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let key = EnergyEvidenceStore.contextKey(for: start, calendar: calendar)
        _energyEntries = Query(filter: #Predicate<EnergyContextEntry> { $0.key == key })
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start && $0.date < end })
    }

    private var status: MealSkipRevertStatus {
        // Observe live energyEntries & meals so status updates immediately upon meal logging or re-marking.
        _ = energyEntries.first?.updatedAt
        _ = meals.count
        return MealCoverageEventService.revertStatus(for: event, in: modelContext)
    }

    private var dayLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(event.businessDay) {
            return "今天"
        }
        return ChineseWeekday.monthDay(for: event.businessDay, calendar: calendar)
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: event.action == .markedSkipped ? "fork.knife" : "arrow.uturn.backward.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(event.action == .markedSkipped ? AppTheme.mealEmphasis : AppTheme.tint)
                    .frame(width: 28, height: 28)
                    .background(AppTheme.insetBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    if event.action == .markedSkipped {
                        Text("已标记「\(dayLabel) \(event.mealType.rawValue)」没吃")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("已撤回「\(dayLabel) \(event.mealType.rawValue)」没吃标记")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("该餐次已恢复待补，可直接回复补记")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if event.action == .markedSkipped {
                if status == .available {
                    Button {
                        revert()
                    } label: {
                        Text("撤回")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: AppTheme.minimumTapTarget)
                            .background(AppTheme.insetBackground, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("撤回\(dayLabel)\(event.mealType.rawValue)没吃标记")
                    .accessibilityIdentifier("meal-skip-revert-button")
                } else {
                    Text(status == .alreadyReverted ? "已撤回" : "已更新")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.insetBackground, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(AppTheme.separator, lineWidth: 0.5)
        }
        .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var statusSubtitle: String {
        switch status {
        case .available:
            "如需补记可随时撤回本次标记"
        case .alreadyReverted:
            "本次标记已撤回"
        case .supersededOrRecorded:
            "该餐次状态已更新，旧标记不可撤回"
        }
    }

    private func revert() {
        do {
            _ = try MealCoverageEventService.revertSkip(
                message: message,
                in: conversationSessions.activeSessionReference,
                context: modelContext
            )
        } catch {
            errorMessage = AppErrorMessage.message(for: error, operation: .save)
        }
    }
}
