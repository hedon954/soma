import SwiftData
import SwiftUI

struct TrainingDayBadge: View {
    let text: String
    var isDeload = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(isDeload ? AppTheme.recoveryAccent : AppTheme.accent)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(isDeload ? AppTheme.recoverySoftTint : AppTheme.insetBackground, in: Capsule())
    }
}

struct TrainingDayTypeChips: View {
    let types: [String]
    let selected: String?
    var allTitle: String?
    var inset: CGFloat = 0
    let onSelect: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let allTitle {
                    chip(allTitle, nil)
                }
                ForEach(types, id: \.self) { chip($0, $0) }
            }
            .padding(.horizontal, inset)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("训练日类型")
    }

    private func chip(_ title: String, _ value: String?) -> some View {
        let isOn = selected == value
        return Button { onSelect(value) } label: {
            Text(title)
                .font(.footnote.weight(isOn ? .medium : .regular))
                .foregroundStyle(isOn ? AppTheme.onAccent : AppTheme.accent)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(isOn ? AppTheme.accentEmphasis : AppTheme.insetBackground, in: Capsule())
                .frame(minHeight: AppTheme.minimumTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("training-day-type-\(title)")
    }
}

/// 教练页、带练和聊天共用的对照卡。
struct TrainingDayComparisonCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let payload: TrainingDayCardPayload

    private var distance: String {
        switch TrainingDayKey.distance(from: payload.date, to: payload.referenceDate) {
        case 0: "今天"
        case 1: "昨天"
        case let days where days > 1: "\(days) 天前"
        default: ""
        }
    }

    var body: some View {
        InlineRecordShell(
            title: [DayKeyText.title(payload.date), distance].filter { !$0.isEmpty }.joined(separator: " · "),
            icon: "clock.arrow.circlepath", iconTint: AppTheme.trainingAccent, iconSoftTint: AppTheme.trainingSoftTint,
            isEditable: false, showsLockWhenReadOnly: false
        ) {
            VStack(alignment: .leading, spacing: 8) {
                badges
                if let summary = payload.summary, !summary.isEmpty {
                    Text(summary).font(.subheadline).foregroundStyle(AppTheme.accent)
                }
                if !payload.skippedDeloadDates.isEmpty {
                    note("已跳过更近的减载日：" + payload.skippedDeloadDates.map(DayKeyText.title).joined(separator: "、"))
                } else if payload.onlyDeloads {
                    note("这类训练目前只有减载日。")
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(payload.exercises.enumerated()), id: \.offset) { _, exercise in
                        Divider()
                        row(exercise)
                    }
                }
            }
        }
        .accessibilityIdentifier("training-day-card")
    }

    @ViewBuilder private var badges: some View {
        let others = payload.tags.map(\.value).filter { $0 != payload.dayType }
        if let type = payload.dayType {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { badgeItems(type, others) }
                HStack(spacing: 6) { badgeItems(type, []) }
            }
        }
    }

    @ViewBuilder private func badgeItems(_ type: String, _ others: [String]) -> some View {
        TrainingDayBadge(text: type)
        if payload.nature == .deload {
            TrainingDayBadge(text: "减载", isDeload: true)
        }
        ForEach(Array(others.prefix(2).enumerated()), id: \.offset) { TrainingDayBadge(text: $0.element) }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "arrow.uturn.right").font(.caption).foregroundStyle(.secondary)
    }

    private func row(_ exercise: TrainingDayCardPayload.Exercise) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(exercise.name).font(.subheadline.weight(.medium)).foregroundStyle(AppTheme.accent)
            Text(exercise.sets).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

struct TrainingDayComparisonPanel: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(TrainingDayIndexScheduler.self) private var scheduler
    @State private var entries: [TrainingDayEntry] = []
    @State private var types: [String] = []
    @State private var type: String?
    @State private var shown: String?
    @State private var payload: TrainingDayCardPayload?
    @State private var loaded = false
    private let today = TrainingDayKey.key(.now)

    private var selection: TrainingDayComparison.Selection {
        type.map { TrainingDayComparison.select($0, before: today, in: entries) } ?? .init()
    }

    private var current: TrainingDayEntry? {
        entries.first { $0.day == (shown ?? selection.entry?.day) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TrainingDayBackfillCard()
                    if !types.isEmpty {
                        TrainingDayTypeChips(types: types, selected: type) {
                            type = $0
                            show(nil)
                        }
                    }
                    if let payload {
                        TrainingDayComparisonCard(payload: payload)
                    } else if loaded, !scheduler.offersBackfill, scheduler.backfill == nil {
                        ContentUnavailableView("暂无可对照的训练", systemImage: "clock.arrow.circlepath", description: Text("有了同类的训练日后会显示在这里。"))
                    }
                }
                .padding(AppTheme.pagePadding)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if payload != nil, shown != nil || !selection.skippedDeloads.isEmpty || current.flatMap({ TrainingDayComparison.earlier(than: $0, in: entries) }) != nil {
                    switcher
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, AppTheme.pagePadding)
                        .background(AppTheme.pageBackground)
                }
            }
            .appPageBackground()
            .navigationTitle("上次同类训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: scheduler.revision) { load() }
    }

    @ViewBuilder private var switcher: some View {
        let earlier = current.flatMap { TrainingDayComparison.earlier(than: $0, in: entries) }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { switchButtons(earlier) }
            VStack(alignment: .leading, spacing: 0) { switchButtons(earlier) }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(AppTheme.accent)
    }

    @ViewBuilder private func switchButtons(_ earlier: TrainingDayEntry?) -> some View {
        if shown != nil {
            Button("回到默认") { show(nil) }.frame(minHeight: AppTheme.minimumTapTarget)
        } else if let skipped = selection.skippedDeloads.first {
            Button("查看减载日") { show(skipped.day) }.frame(minHeight: AppTheme.minimumTapTarget)
        }
        if let earlier {
            Button("更早一次") { show(earlier.day) }.frame(minHeight: AppTheme.minimumTapTarget)
        }
    }

    private func load() {
        entries = TrainingDayStore.entries(in: modelContext)
        types = TrainingDayStore.candidates(today: today, entries: entries, in: modelContext)
        if type == nil || !types.contains(type ?? "") {
            type = types.first
            shown = nil
        }
        show(shown)
        loaded = true
    }

    private func show(_ day: String?) {
        shown = day
        let picked = selection
        payload = (day ?? picked.entry?.day).flatMap {
            TrainingDayCardPayload.make(day: $0, reference: today, selection: day == nil ? picked : nil, in: modelContext)
        }
    }
}

struct TrainingDayBackfillCard: View {
    @Environment(TrainingDayIndexScheduler.self) private var scheduler

    var body: some View {
        if let progress = scheduler.backfill {
            AppCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("正在整理 \(progress.done)/\(progress.total) 天").font(.subheadline.monospacedDigit())
                        Spacer()
                        Button("停止") { scheduler.cancelBackfill() }.frame(minHeight: AppTheme.minimumTapTarget)
                    }
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))).tint(AppTheme.consistencyAccent)
                    Text("停止后已整理的会保留。").font(.caption).foregroundStyle(.secondary)
                }
            }
        } else if scheduler.offersBackfill {
            let count = scheduler.missingDays.count
            AppCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label {
                        Text("整理过往训练").font(.headline)
                    } icon: {
                        Image(systemName: "square.stack.3d.up").foregroundStyle(AppTheme.consistencyAccent)
                    }
                    Text("把最近 90 天里 \(count) 个训练日按你的练法归类，之后可以按类型筛选、对照上次同类训练。训练记录和当天聊天文字会发给已配置的模型，预估费用\(TrainingDayIndexScheduler.costText(days: count))。")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("开始整理") { scheduler.startBackfill() }.appPrimaryButtonStyle()
                            .accessibilityIdentifier("training-day-backfill-start")
                        Button("以后再说") { scheduler.dismissBackfill() }.appSecondaryButtonStyle()
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
        }
    }
}

/// 快捷按钮上方单独一行的对照入口。
struct CoachTrainingDayEntry: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.coachTabIsActive) private var isActive
    @Environment(TrainingDayIndexScheduler.self) private var scheduler
    @State private var target: TrainingDayEntry?
    @State private var isPresented = false

    private var title: String? {
        if let progress = scheduler.backfill {
            return "正在整理训练 \(progress.done)/\(progress.total)"
        }
        if let target {
            return TrainingDayComparison.entryTitle(for: target.type)
        }
        return scheduler.offersBackfill ? "整理过往训练" : nil
    }

    private var detail: String? {
        guard scheduler.backfill == nil, let target else { return nil }
        let days = TrainingDayKey.distance(from: target.day, to: TrainingDayKey.key(.now))
        let distance = days == 1 ? "昨天" : "\(days) 天前"
        return target.content.nature == .deload ? "减载 · \(distance)" : distance
    }

    var body: some View {
        VStack(spacing: 0) {
            if let title {
                Button { isPresented = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(AppTheme.consistencyAccent)
                        Text(title).fontWeight(.medium).foregroundStyle(AppTheme.accent).lineLimit(1)
                        if let detail {
                            Text(detail).foregroundStyle(AppTheme.accent.opacity(0.7)).lineLimit(1).layoutPriority(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up").font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.accent.opacity(0.7))
                    }
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous))
                    .frame(minHeight: AppTheme.minimumTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([title, detail].compactMap { $0 }.joined(separator: "，"))
                .accessibilityHint("打开上次同类训练")
                .accessibilityIdentifier("coach-training-comparison")
                .sheet(isPresented: $isPresented) { TrainingDayComparisonPanel() }
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: "\(scheduler.revision)-\(isActive)") {
            let today = TrainingDayKey.key(.now)
            let entries = TrainingDayStore.entries(in: modelContext)
            target = entries.isEmpty ? nil : TrainingDayStore.candidates(today: today, entries: entries, in: modelContext).first
                .flatMap { TrainingDayComparison.select($0, before: today, in: entries).entry }
        }
    }
}

struct GuidedTrainingDayEntry: View {
    @Environment(\.modelContext) private var modelContext
    @State private var hasIndex = false
    @State private var isPresented = false

    var body: some View {
        Group {
            if hasIndex {
                Button { isPresented = true } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.headline)
                            .frame(width: AppTheme.minimumTapTarget, height: AppTheme.minimumTapTarget)
                            .background(.thinMaterial, in: Circle())
                        Text("对照").font(.caption2)
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("上次同类训练")
                .accessibilityIdentifier("guided-training-comparison")
                .sheet(isPresented: $isPresented) { TrainingDayComparisonPanel() }
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task {
            let descriptor = FetchDescriptor<TrainingDayIndex>(predicate: #Predicate { $0.primaryTag != "" })
            hasIndex = ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
        }
    }
}
