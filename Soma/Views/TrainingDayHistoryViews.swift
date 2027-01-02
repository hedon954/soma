import SwiftData
import SwiftUI

struct TrainingDayRowState: Equatable {
    var content: TrainingDayContent
    var status: TrainingDayIndexStatus
}

/// 「全部训练」页持有的索引状态。
@Observable
@MainActor
final class TrainingDayHistoryModel {
    private(set) var rows: [String: TrainingDayRowState] = [:]
    private(set) var entries: [TrainingDayEntry] = []
    var selectedType: String?
    var openedDay: String?
    private var loadedDays = 0
    private let pageDays = 10

    var types: [String] {
        TrainingDayComparison.types(entries)
    }

    func reload(in context: ModelContext) {
        let indexes = TrainingDayStore.indexes(limit: 2000, in: context)
        rows = Dictionary(indexes.map { ($0.dayKey, TrainingDayRowState(content: $0.content, status: $0.status)) }, uniquingKeysWith: { first, _ in first })
        entries = indexes.filter(\.hasContent).map { TrainingDayEntry(day: $0.dayKey, content: $0.content) }
        if let selectedType, !types.contains(selectedType) {
            self.selectedType = nil
        }
    }

    /// 先由索引得到日期，再按整天取记录。
    func page(filter: WorkoutHistoryDateFilter, reset: Bool, keeping: Bool = false, in context: ModelContext) -> (workouts: [WorkoutEntry], hasMore: Bool) {
        let interval = filter.dateInterval()
        let days = entries.filter { entry in
            guard entry.type == selectedType, let date = TrainingDayKey.date(entry.day) else { return false }
            return interval.map { date >= $0.start && date < $0.end } ?? true
        }.map(\.day)
        let start = reset || keeping ? 0 : loadedDays
        loadedDays = min(days.count, keeping ? max(loadedDays, pageDays) : start + pageDays)
        let workouts = days[min(start, loadedDays) ..< loadedDays].flatMap { TrainingDayStore.workouts(on: $0, in: context).reversed() }
        return (workouts, loadedDays < days.count)
    }
}

struct TrainingDayHistoryHeader: View {
    @Environment(TrainingDayIndexScheduler.self) private var scheduler
    let model: TrainingDayHistoryModel

    private var showsNotice: Bool {
        scheduler.isAvailable && scheduler.autoEnabled && !scheduler.noticeSeen
    }

    var body: some View {
        if showsNotice || scheduler.offersBackfill || scheduler.backfill != nil || !model.types.isEmpty {
            content
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            cards.padding(.horizontal, HistoryDayCardLayout.horizontalInset)
            if !model.types.isEmpty {
                TrainingDayTypeChips(types: model.types, selected: model.selectedType, allTitle: "全部类型", inset: HistoryDayCardLayout.horizontalInset) {
                    model.selectedType = $0
                }
            }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var cards: some View {
        if showsNotice {
            AppCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("自动整理训练日").font(.subheadline.weight(.medium))
                    Text("记录训练后，会把当天训练和相关聊天文字发给已配置的模型，生成类型和摘要，每次不到 0.01 元。可在右上角菜单关闭。")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack(spacing: 16) {
                        Button("知道了") { scheduler.dismissNotice() }
                        Button("关闭自动整理") {
                            scheduler.setAutoEnabled(false)
                            scheduler.dismissNotice()
                        }
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(AppTheme.accent)
                    .frame(minHeight: AppTheme.minimumTapTarget)
                }
            }
        }
        TrainingDayBackfillCard()
    }
}

struct TrainingDayHistoryTags: View {
    @Environment(TrainingDayIndexScheduler.self) private var scheduler
    let day: String
    let model: TrainingDayHistoryModel

    var body: some View {
        let row = model.rows[day]
        if row != nil || scheduler.isAvailable {
            Button { model.openedDay = day } label: {
                HStack(spacing: 6) {
                    if let row, !row.content.primaryTag.isEmpty {
                        TrainingDayBadge(text: row.content.primaryTag)
                        if row.content.nature == .deload {
                            TrainingDayBadge(text: "减载", isDeload: true)
                        }
                        Text(row.content.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text(placeholder(row)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                .frame(minHeight: AppTheme.minimumTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看和修改这一天的训练归类")
            .accessibilityIdentifier("training-day-tags")
            .historyDayCardRow(edge: .middle)
        }
    }

    private func placeholder(_ row: TrainingDayRowState?) -> String {
        if scheduler.isQueued(day) {
            return "正在整理…"
        }
        switch row?.status {
        case .pending: return "稍后自动整理"
        case .failed: return "整理失败，点按重试"
        default: return "添加训练归类"
        }
    }
}

private struct TrainingDayHistoryChrome: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(TrainingDayIndexScheduler.self) private var scheduler
    @Bindable var model: TrainingDayHistoryModel
    let onFilterChange: () -> Void
    let onDataChange: () -> Void
    @State private var showsArrangements = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if scheduler.isAvailable {
                            Toggle("自动整理训练日", isOn: Binding(get: { scheduler.autoEnabled }, set: { scheduler.setAutoEnabled($0) }))
                                .appToggleStyle()
                            if !scheduler.missingDays.isEmpty, scheduler.backfill == nil {
                                Button("整理过往 \(scheduler.missingDays.count) 天（\(TrainingDayIndexScheduler.costText(days: scheduler.missingDays.count))）") {
                                    scheduler.startBackfill()
                                }
                            }
                        }
                        Button("训练安排", systemImage: "calendar.badge.clock") { showsArrangements = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("训练归类选项")
                    .accessibilityIdentifier("training-day-menu")
                }
            }
            .task(id: scheduler.revision) {
                model.reload(in: modelContext)
                onDataChange()
            }
            .onChange(of: model.selectedType) { onFilterChange() }
            .navigationDestination(item: $model.openedDay) { TrainingDayIndexEditor(day: $0) }
            .navigationDestination(isPresented: $showsArrangements) { TrainingArrangementListView() }
    }
}

extension View {
    func trainingDayHistoryChrome(_ model: TrainingDayHistoryModel, onFilterChange: @escaping () -> Void, onDataChange: @escaping () -> Void) -> some View {
        modifier(TrainingDayHistoryChrome(model: model, onFilterChange: onFilterChange, onDataChange: onDataChange))
    }
}

struct TrainingArrangementListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TrainingArrangement.startDay, order: .reverse) private var stored: [TrainingArrangement]

    private var items: [TrainingArrangement] {
        stored.filter { $0.isInferred != true }
    }

    @State private var errorMessage: String?

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("还没有训练安排", systemImage: "calendar.badge.clock", description: Text("在聊天里告诉教练「下周减载」这类安排，会记在这里。"))
                    .listRowBackground(Color.clear)
            }
            ForEach(items, id: \.id) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.content).font(.subheadline)
                        if item.nature == .deload {
                            TrainingDayBadge(text: "减载", isDeload: true)
                        }
                    }
                    Text(period(item)).font(.caption).foregroundStyle(.secondary)
                }
                .listRowBackground(AppTheme.cardBackground)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        do { try TrainingDayStore.delete(item, in: modelContext) } catch {
                            errorMessage = AppErrorMessage.message(for: error, operation: .delete)
                        }
                    } label: { Label("删除", systemImage: "trash") }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appPageBackground()
        .navigationTitle("训练安排")
        .navigationBarTitleDisplayMode(.inline)
        .alert("删除失败", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private func period(_ item: TrainingArrangement) -> String {
        if item.isForNext {
            return "下一次"
        }
        return item.startDay == item.endDay ? DayKeyText.title(item.startDay) : "\(DayKeyText.title(item.startDay)) – \(DayKeyText.title(item.endDay))"
    }
}

struct TrainingDayIndexScope: ViewModifier {
    let scheduler: TrainingDayIndexScheduler
    let ai: AIService
    let dataSpace: DataSpaceController
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .environment(scheduler)
            .task { bind() }
            .onChange(of: dataSpace.migrationState) { bind() }
            .onChange(of: dataSpace.activeSpace) { bind() }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    bind()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { scheduler.saved($0) }
            .onReceive(NotificationCenter.default.publisher(for: .guidedWorkoutDidComplete)) { _ in scheduler.guidedWorkoutCompleted() }
            .onReceive(NotificationCenter.default.publisher(for: .personalDataDidReplace)) { _ in
                scheduler.reset()
                bind()
            }
    }

    private func bind() {
        guard dataSpace.migrationState == .ready else { return }
        let generates = dataSpace.activeSpace == .personal || ScriptedModelFixture.generatesTrainingDays
        ScriptedCoachDataFixture.seedIfRequested(in: dataSpace.activeContainer.mainContext)
        scheduler.bind(
            context: dataSpace.activeContainer.mainContext,
            complete: generates ? TrainingDayIndexGenerator.completion(ai) : nil,
            hasKey: { ai.hasRequiredAPIKey }
        )
    }
}
