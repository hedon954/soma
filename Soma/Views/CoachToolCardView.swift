import SwiftData
import SwiftUI

struct CoachToolCardView: View {
    let card: CoachToolCard
    let message: CoachMessage
    let isEditable: Bool
    var onExpand: () -> Void = {}

    var body: some View {
        switch card {
        case let .dailyMeals(payload):
            DailyMealsCardView(payload: payload, message: message, isEditable: isEditable, onExpand: onExpand)
        case let .trainingDay(payload):
            TrainingDayComparisonCard(payload: payload)
        }
    }
}

enum DayKeyText {
    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .current, year: parts[0], month: parts[1], day: parts[2]))
    }

    static func title(_ key: String) -> String {
        date(key)?.formatted(.dateTime.month().day().weekday(.abbreviated)) ?? key
    }
}

struct DailyMealsCardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let payload: DailyMealsCardPayload
    let message: CoachMessage
    let isEditable: Bool
    var onExpand: () -> Void = {}
    @State private var live: [Int64: MealEntry] = [:]
    @State private var loaded = false
    @State private var expanded: Int64?

    private func liveMeal(_ id: Int64) -> MealEntry? {
        guard isEditable, let meal = live[id], !meal.isDeleted, meal.modelContext != nil else { return nil }
        return meal
    }

    private var rows: [MealCardSnapshot] {
        guard isEditable, loaded else { return payload.rows(from: message.mealCardSnapshots) }
        return payload.rows(from: payload.recordIDs.compactMap(liveMeal).map(MealCardSnapshot.init(meal:)))
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: 6) {
            InlineRecordShell(
                title: "\(DayKeyText.title(payload.date)) 饮食", icon: "fork.knife",
                iconTint: AppTheme.mealAccent, iconSoftTint: AppTheme.mealSoftTint,
                isEditable: false, showsLockWhenReadOnly: false
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty {
                        Text("这一天还没有饮食记录")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
                    } else {
                        header(rows)
                        ForEach(rows, id: \.recordID) { row in
                            Divider()
                            rowView(row)
                        }
                    }
                }
            }
            .accessibilityIdentifier("daily-meals-card")
            if let expanded, let meal = liveMeal(expanded) {
                InlineMealCards(meal: meal, sourceMessage: message, isEditable: true).id(expanded)
            }
        }
        .task(id: isEditable) { reload() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in reload() }
    }

    private func reload() {
        guard isEditable else { return }
        live = Dictionary(payload.recordIDs.compactMap { id in
            ConversationRecorder.meal(businessID: id, in: modelContext).map { (id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        loaded = true
    }

    private func header(_ rows: [MealCardSnapshot]) -> some View {
        let totals = DailyMealsCardPayload.totals(rows)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(energy(totals)).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                Text("千卡").font(.caption).foregroundStyle(.secondary)
            }
            Text(caption(rows.count, totals)).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }

    private func caption(_ count: Int, _ totals: MealNutritionTotals) -> String {
        var parts = ["\(count) 餐"]
        if let protein = totals.knownProtein {
            parts.append("蛋白质 \(totals.proteinIsComplete ? "" : "≥")\(Int(protein.rounded())) 克")
        }
        if !isEditable {
            parts.append("当时记录")
        }
        return parts.joined(separator: " · ")
    }

    private func energy(_ totals: MealNutritionTotals) -> String {
        totals.knownCalories.map { "\(totals.caloriesIsComplete ? "" : "≥")\($0)" } ?? "—"
    }

    @ViewBuilder
    private func rowView(_ row: MealCardSnapshot) -> some View {
        let isOpen = expanded == row.recordID
        let canOpen = isEditable ? liveMeal(row.recordID) != nil : !row.items.isEmpty
        let content = rowContent(row, isOpen: isOpen, canOpen: canOpen)
        if canOpen {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expanded = isOpen ? nil : row.recordID
                } completion: {
                    if !isOpen, isEditable {
                        onExpand()
                    }
                }
            } label: { content }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? "收起" : isEditable ? "展开并修改" : "展开菜品")
                .accessibilityIdentifier("daily-meals-row-\(row.recordID)")
        } else {
            content.accessibilityElement(children: .combine)
        }
        if isOpen, !isEditable {
            ForEach(row.items) { MealItemReadOnlyRow(item: $0) }
        }
    }

    private func rowContent(_ row: MealCardSnapshot, isOpen: Bool, canOpen: Bool) -> some View {
        let meta = [row.occurredAt?.formatted(date: .omitted, time: .shortened), row.mealType.rawValue].compactMap { $0 }.joined(separator: " · ")
        let kcal = MealNutritionTotals.derive(from: row.itemsOrWholeMeal)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meta).font(.caption).foregroundStyle(.secondary)
                    Text(row.title).font(.subheadline).foregroundStyle(AppTheme.accent).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(kcal.knownCalories == nil ? "—" : "\(energy(kcal)) 千卡")
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.accent)
            }
            if canOpen {
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: AppTheme.minimumTapTarget)
        .contentShape(Rectangle())
    }
}
