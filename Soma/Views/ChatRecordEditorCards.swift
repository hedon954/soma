import SwiftData
import SwiftUI

private struct WorkoutAutosaveValue: Equatable {
    var exercise: String
    var draft: WorkoutRecordDraft
    var calories: String
}

private struct BodyAutosaveValue: Equatable {
    var weight: String
    var bodyFat: String
    var notes: String
}

private struct GymAutosaveValue: Equatable {
    var name: String
    var notes: String
    var isCurrent: Bool
}

enum ChatRecordEditPolicy {
    static func latestEditableAssistantMessageID(
        in messages: [CoachMessage]
    ) -> UUID? {
        guard let last = messages.last(where: {
            !$0.isManualCorrectionReceipt && !$0.isSystemEventMessage
        }), last.isFromCoach else { return nil }
        return last.id
    }
}

/// ADR 0085：一条记录引用一张原位卡，卡片由 `AgentTurnTranscript` 插在产生它的那一步之后。
struct ChatRecordEditorCard: View {
    let reference: AgentRecordReference
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    var allowsDeferredLoad = false

    var body: some View {
        switch reference.recordType {
        case ConversationIntent.workout.rawValue:
            WorkoutRecordCardLookup(
                recordID: reference.recordID,
                sourceMessage: sourceMessage,
                isEditable: isEditable,
                allowsDeferredLoad: allowsDeferredLoad
            )
        case ConversationIntent.meal.rawValue:
            MealRecordCardLookup(
                recordID: reference.recordID,
                sourceMessage: sourceMessage,
                isEditable: isEditable,
                allowsDeferredLoad: allowsDeferredLoad
            )
        case ConversationIntent.body.rawValue:
            BodyRecordCardLookup(
                recordID: reference.recordID,
                sourceMessage: sourceMessage,
                isEditable: isEditable,
                allowsDeferredLoad: allowsDeferredLoad
            )
        case ConversationIntent.gym.rawValue:
            GymRecordCardLookup(
                recordID: reference.recordID,
                sourceMessage: sourceMessage,
                isEditable: isEditable,
                allowsDeferredLoad: allowsDeferredLoad
            )
        default:
            EmptyView()
        }
    }
}

private struct WorkoutRecordCardLookup: View {
    @Environment(\.modelContext) private var modelContext
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    let allowsDeferredLoad: Bool
    private let recordID: Int64
    @State private var record: WorkoutEntry?
    @State private var loggingProfile: ExerciseLoggingProfileSnapshot?

    init(
        recordID: Int64,
        sourceMessage: CoachMessage?,
        isEditable: Bool,
        allowsDeferredLoad: Bool
    ) {
        self.recordID = recordID
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        self.allowsDeferredLoad = allowsDeferredLoad
    }

    var body: some View {
        if let current = resolved {
            InlineWorkoutCard(
                workout: current.entry,
                loggingProfile: current.profile,
                sourceMessage: sourceMessage,
                isEditable: isEditable
            )
        } else {
            Color.clear.frame(height: 0)
                .task(id: "\(allowsDeferredLoad)-\(recordID)") { await loadRecord() }
        }
    }

    private var resolved: (entry: WorkoutEntry, profile: ExerciseLoggingProfileSnapshot?)? {
        if let record {
            return (record, loggingProfile)
        }
        return ChatRecordCardCache.workout(recordID, in: modelContext)
    }

    private func loadRecord() async {
        guard record == nil else { return }
        await Task.yield()
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.businessID == recordID }
        )
        descriptor.fetchLimit = 1
        guard !Task.isCancelled,
              let loaded = try? modelContext.fetch(descriptor).first
        else { return }
        let profile = ChatRecordCardCache.linkedProfile(for: loaded, in: modelContext)
        ChatRecordCardCache.store(workout: loaded, profile: profile, in: modelContext)
        loggingProfile = profile
        record = loaded
    }
}

private struct MealRecordCardLookup: View {
    @Environment(\.modelContext) private var modelContext
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    let allowsDeferredLoad: Bool
    private let recordID: Int64
    @State private var record: MealEntry?

    init(
        recordID: Int64,
        sourceMessage: CoachMessage?,
        isEditable: Bool,
        allowsDeferredLoad: Bool
    ) {
        self.recordID = recordID
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        self.allowsDeferredLoad = allowsDeferredLoad
    }

    var body: some View {
        if let meal = record ?? ChatRecordCardCache.meal(recordID, in: modelContext) {
            InlineMealCards(
                meal: meal,
                sourceMessage: sourceMessage,
                isEditable: isEditable
            )
        } else {
            Color.clear.frame(height: 0)
                .task(id: "\(allowsDeferredLoad)-\(recordID)") { await loadRecord() }
        }
    }

    private func loadRecord() async {
        guard record == nil else { return }
        await Task.yield()
        var descriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.businessID == recordID }
        )
        descriptor.fetchLimit = 1
        guard !Task.isCancelled,
              let loaded = try? modelContext.fetch(descriptor).first
        else { return }
        ChatRecordCardCache.store(meal: loaded, in: modelContext)
        record = loaded
    }
}

private struct BodyRecordCardLookup: View {
    @Environment(\.modelContext) private var modelContext
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    let allowsDeferredLoad: Bool
    private let recordID: Int64
    @State private var record: BodyEntry?

    init(
        recordID: Int64,
        sourceMessage: CoachMessage?,
        isEditable: Bool,
        allowsDeferredLoad: Bool
    ) {
        self.recordID = recordID
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        self.allowsDeferredLoad = allowsDeferredLoad
    }

    var body: some View {
        if let entry = record ?? ChatRecordCardCache.body(recordID, in: modelContext) {
            InlineBodyCard(
                entry: entry,
                sourceMessage: sourceMessage,
                isEditable: isEditable
            )
        } else {
            Color.clear.frame(height: 0)
                .task(id: "\(allowsDeferredLoad)-\(recordID)") { await loadRecord() }
        }
    }

    private func loadRecord() async {
        guard record == nil else { return }
        await Task.yield()
        var descriptor = FetchDescriptor<BodyEntry>(
            predicate: #Predicate { $0.businessID == recordID }
        )
        descriptor.fetchLimit = 1
        guard !Task.isCancelled,
              let loaded = try? modelContext.fetch(descriptor).first
        else { return }
        ChatRecordCardCache.store(body: loaded, in: modelContext)
        record = loaded
    }
}

private struct GymRecordCardLookup: View {
    @Environment(\.modelContext) private var modelContext
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    let allowsDeferredLoad: Bool
    private let recordID: Int64
    @State private var record: GymProfile?

    init(
        recordID: Int64,
        sourceMessage: CoachMessage?,
        isEditable: Bool,
        allowsDeferredLoad: Bool
    ) {
        self.recordID = recordID
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        self.allowsDeferredLoad = allowsDeferredLoad
    }

    var body: some View {
        if let gym = record ?? ChatRecordCardCache.gym(recordID, in: modelContext) {
            InlineGymCard(
                gym: gym,
                sourceMessage: sourceMessage,
                isEditable: isEditable
            )
        } else {
            Color.clear.frame(height: 0)
                .task(id: "\(allowsDeferredLoad)-\(recordID)") { await loadRecord() }
        }
    }

    private func loadRecord() async {
        guard record == nil else { return }
        await Task.yield()
        var descriptor = FetchDescriptor<GymProfile>(
            predicate: #Predicate { $0.businessID == recordID }
        )
        descriptor.fetchLimit = 1
        guard !Task.isCancelled,
              let loaded = try? modelContext.fetch(descriptor).first
        else { return }
        ChatRecordCardCache.store(gym: loaded, in: modelContext)
        record = loaded
    }
}

private struct InlineWorkoutCard: View {
    @Environment(\.modelContext) private var modelContext
    let workout: WorkoutEntry
    let loggingProfile: ExerciseLoggingProfileSnapshot?
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    @State private var exercise: String
    @State private var workoutDraft: WorkoutRecordDraft
    @State private var caloriesText: String
    @State private var showsDelete = false
    @State private var saveState: InlineRecordSaveState = .idle
    @State private var pendingSideModeChange: WorkoutRecordSideMode?
    @State private var showsSplitConfirmation = false
    @State private var showsMergeConfirmation = false
    @State private var showsDetail = false

    init(
        workout: WorkoutEntry,
        loggingProfile: ExerciseLoggingProfileSnapshot?,
        sourceMessage: CoachMessage?,
        isEditable: Bool
    ) {
        self.workout = workout
        self.loggingProfile = loggingProfile
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        _exercise = State(initialValue: workout.exercise)
        _workoutDraft = State(
            initialValue: WorkoutRecordDraft(
                evidence: workout.setEntries,
                loggingProfile: loggingProfile
            )
        )
        _caloriesText = State(
            initialValue: workout.estimatedCalories.map(String.init) ?? ""
        )
    }

    var body: some View {
        InlineRecordShell(
            title: exercise.isEmpty ? "训练记录" : exercise,
            titleText: isEditable ? $exercise : nil,
            icon: "dumbbell.fill",
            iconTint: .white,
            iconSoftTint: AppTheme.trainingAccent,
            isEditable: isEditable,
            saveState: $saveState,
            onSave: save,
            onDelete: { showsDelete = true },
            readOnlyStatus: .saved,
            contentPadding: 10,
            accessory: {
                WorkoutRecordHeaderChips(
                    targetKind: workoutDraft.headerTargetKindLabel,
                    side: workoutDraft.headerSideLabel,
                    selectedSideMode: workoutDraft.uniformSideMode,
                    onSelectSideMode: isEditable ? handleSideModeSelection : nil
                )
            }
        ) {
            WorkoutLogicalGroupsEditor(
                draft: $workoutDraft,
                isEditable: isEditable,
                fallbackRestSeconds: workout.restSeconds,
                density: .chatCompact,
                showsAddButton: false
            )
            if isEditable || workout.estimatedCalories != nil || !caloriesText.isEmpty {
                HStack(spacing: 12) {
                    if isEditable {
                        Button {
                            workoutDraft.appendGroup()
                        } label: {
                            Label("添加一组", systemImage: "plus.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: AppTheme.minimumTapTarget)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.tint)
                        .frame(minHeight: AppTheme.minimumTapTarget)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("inline-workout-add-group")
                        .accessibilityHint("在末尾添加一个新的逻辑组")
                    }

                    Spacer(minLength: 8)

                    if isEditable {
                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill")
                                .font(.caption)
                                .foregroundStyle(AppTheme.trainingAccent)
                            InlineTextValue(
                                placeholder: "kcal",
                                text: $caloriesText,
                                font: .caption.monospacedDigit(),
                                keyboard: .numberPad,
                                suffix: caloriesText.isEmpty ? nil : "kcal",
                                accessibilityTitle: "预计消耗，千卡"
                            )
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("inline-workout-calories")
                    } else if let calories = workout.estimatedCalories {
                        Label("约 \(calories) kcal", systemImage: "flame.fill")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("预计消耗约 \(calories) 千卡")
                            .accessibilityIdentifier("inline-workout-calories")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("inline-workout-footer")
            }
            Button {
                showsDetail = true
            } label: {
                Text("查看详情")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        AppTheme.trainingSoftTint,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .foregroundStyle(AppTheme.trainingAccent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("inline-workout-open-detail")
            .accessibilityHint("打开这条训练记录的详情并继续编辑")
        }
        .navigationDestination(isPresented: $showsDetail) {
            WorkoutRecordDetailView(workout: workout)
        }
        .confirmationDialog("删除这条训练记录？", isPresented: $showsDelete) {
            Button("删除记录", role: .destructive, action: deleteRecord)
        }
        .confirmationDialog(
            "改为\(pendingSideModeChange?.displayName ?? "双侧拆记")",
            isPresented: $showsSplitConfirmation,
            titleVisibility: .visible
        ) {
            if let target = pendingSideModeChange {
                Button("原数值是每侧各做（左右保持相同）") {
                    workoutDraft.convertSideMode(to: target, splitStrategy: .perSideSameReps)
                    pendingSideModeChange = nil
                }
                if workoutDraft.canSplitTotalEvenlyToTwoSided {
                    Button("原数值是两侧总和（均分到左右）") {
                        workoutDraft.convertSideMode(to: target, splitStrategy: .splitTotalEvenly)
                        pendingSideModeChange = nil
                    }
                }
                Button("清空每侧次数/时长，稍后手填") {
                    workoutDraft.convertSideMode(to: target, splitStrategy: .clearRepsForManualInput)
                    pendingSideModeChange = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingSideModeChange = nil
            }
        } message: {
            Text("仅修改本次记录，不影响动作库默认。请确认原有次数或时长的含义以防容量翻倍。")
        }
        .confirmationDialog(
            "改为单条记录",
            isPresented: $showsMergeConfirmation,
            titleVisibility: .visible
        ) {
            if let target = pendingSideModeChange {
                Button("保留单侧数值") {
                    workoutDraft.convertSideMode(to: target, mergeStrategy: .keepSingleSideValue)
                    pendingSideModeChange = nil
                }
                Button("清空次数/时长，稍后手填") {
                    workoutDraft.convertSideMode(to: target, mergeStrategy: .clearValuesForManualInput)
                    pendingSideModeChange = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingSideModeChange = nil
            }
        } message: {
            Text("将左右两条记录合并为单条，仅影响本次记录。")
        }
        .inlineRecordAutosave(
            value: WorkoutAutosaveValue(
                exercise: exercise,
                draft: workoutDraft,
                calories: caloriesText
            ),
            isEnabled: isEditable,
            state: $saveState,
            save: save
        )
    }

    private func handleSideModeSelection(_ target: WorkoutRecordSideMode) {
        guard target != workoutDraft.uniformSideMode else { return }
        if target.isTwoSided, workoutDraft.requiresSplitConfirmationForTwoSided {
            pendingSideModeChange = target
            showsSplitConfirmation = true
        } else if !target.isTwoSided, workoutDraft.requiresMergeConfirmationFromTwoSided {
            pendingSideModeChange = target
            showsMergeConfirmation = true
        } else {
            workoutDraft.convertSideMode(to: target)
        }
    }

    private func save() -> Bool {
        let previousExerciseID = workout.exerciseID
        let normalized = exercise.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, workoutDraft.isValid else { return false }
        let previous = (workout.exercise, workout.exerciseID, workout.setEntries, workout.estimatedCalories)
        let nameKey = ExerciseLibraryStore.canonicalNameKey(normalized)
        if let exerciseID = workout.exerciseID {
            var descriptor = FetchDescriptor<ExerciseDefinition>(
                predicate: #Predicate { $0.id == exerciseID }
            )
            descriptor.fetchLimit = 1
            if let current = try? modelContext.fetch(descriptor).first,
               current.canonicalNameKey != nameKey
            {
                workout.exerciseID = nil
            }
        }
        workout.exercise = normalized
        let definition = try? ExerciseLibraryStore.linkedExercise(
            for: workout,
            in: modelContext,
            persist: true,
            allowCreate: true,
            saveChanges: false
        )
        exercise = definition?.canonicalName ?? normalized
        if let definition {
            workoutDraft.applyLoggingProfile(
                ExerciseLoggingProfileSnapshot(definition)
            )
        }
        workout.setEntries = workoutDraft.evidence
        ExerciseWorkoutIndex.sync(
            workout,
            previousExerciseID: previousExerciseID,
            in: modelContext
        )
        WorkoutCalorieCalculator.refreshStoredEstimate(
            workout,
            in: modelContext,
            calorieOverride: Int(
                caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
        caloriesText = workout.estimatedCalories.map(String.init) ?? ""
        do {
            let current = (workout.exercise, workout.exerciseID, workout.setEntries, workout.estimatedCalories)
            if current != previous {
                try RecordCorrectionReceipt.record(
                    "训练记录 \(AgentFacingRecordID.correctionToken(workout.businessID)) 已改为 \(workout.exercise)，\(WorkoutHistoryFormatter.text(for: workout))",
                    sessionID: sourceMessage?.sessionID ?? workout.sourceSessionID, recordDate: workout.date, in: modelContext
                )
            }
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback(refreshing: workout)
            return false
        }
    }

    private func deleteRecord() {
        sourceMessage?.recordManualCorrection(
            "训练记录 \(AgentFacingRecordID.correctionToken(workout.businessID)) 已由用户删除"
        )
        try? GuidedWorkoutRecordStore.delete(workout, in: modelContext)
    }
}

private struct InlineBodyCard: View {
    @Environment(\.modelContext) private var modelContext
    let entry: BodyEntry
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    @State private var weight: String
    @State private var bodyFat: String
    @State private var notes: String
    @State private var showsDelete = false
    @State private var saveState: InlineRecordSaveState = .idle

    init(entry: BodyEntry, sourceMessage: CoachMessage?, isEditable: Bool) {
        self.entry = entry
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        _weight = State(initialValue: entry.weight.map { $0.formatted() } ?? "")
        _bodyFat = State(initialValue: entry.bodyFat.map { $0.formatted() } ?? "")
        _notes = State(initialValue: entry.notes)
    }

    private var canEdit: Bool {
        isEditable && !entry.isHealthImported
    }

    var body: some View {
        InlineRecordShell(
            title: "身体记录",
            icon: "scalemass",
            iconTint: AppTheme.bodyAccent,
            iconSoftTint: AppTheme.bodySoftTint,
            isEditable: canEdit,
            saveState: $saveState,
            onSave: save,
            onDelete: { showsDelete = true }
        ) {
            if canEdit {
                HStack(spacing: 6) {
                    compactMetric("kg", text: $weight, decimal: true)
                    compactMetric("%", text: $bodyFat, decimal: true)
                }
                TextField("备注", text: $notes, axis: .vertical)
                    .font(.caption)
                    .textFieldStyle(.plain)
                    .lineLimit(1 ... 2)
            } else {
                Text(
                    [
                        entry.weight.map { "\($0.formatted()) kg" },
                        entry.bodyFat.map { "体脂 \($0.formatted())%" }
                    ].compactMap { $0 }.joined(separator: " · ")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("删除这条身体记录？", isPresented: $showsDelete) {
            Button("删除记录", role: .destructive, action: deleteRecord)
        }
        .inlineRecordAutosave(
            value: BodyAutosaveValue(
                weight: weight,
                bodyFat: bodyFat,
                notes: notes
            ),
            isEnabled: canEdit,
            state: $saveState,
            save: save
        )
    }

    private func save() -> Bool {
        guard !entry.isHealthImported else { return false }
        let values = (Double(weight), Double(bodyFat), notes.trimmingCharacters(in: .whitespacesAndNewlines))
        guard values != (entry.weight, entry.bodyFat, entry.notes) else { return true }
        (entry.weight, entry.bodyFat, entry.notes) = values
        let measurement = [entry.weight.map { "体重 \($0.formatted()) kg" } ?? "体重未填写",
                           entry.bodyFat.map { "体脂 \($0.formatted())%" } ?? "体脂未填写"].joined(separator: "，")
        do {
            try RecordCorrectionReceipt.record(
                "身体记录 \(AgentFacingRecordID.correctionToken(entry.businessID)) 已更新，\(measurement)",
                sessionID: sourceMessage?.sessionID ?? entry.sourceSessionID, recordDate: entry.date, in: modelContext
            )
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback(refreshing: entry)
            return false
        }
    }

    private func deleteRecord() {
        sourceMessage?.recordManualCorrection(
            "身体记录 \(AgentFacingRecordID.correctionToken(entry.businessID)) 已由用户删除"
        )
        modelContext.delete(entry)
        try? modelContext.save()
    }
}

private struct InlineGymCard: View {
    @Environment(\.modelContext) private var modelContext
    let gym: GymProfile
    let sourceMessage: CoachMessage?
    let isEditable: Bool
    @State private var name: String
    @State private var notes: String
    @State private var isCurrent: Bool
    @State private var showsDelete = false
    @State private var saveState: InlineRecordSaveState = .idle

    init(gym: GymProfile, sourceMessage: CoachMessage?, isEditable: Bool) {
        self.gym = gym
        self.sourceMessage = sourceMessage
        self.isEditable = isEditable
        _name = State(initialValue: gym.name)
        _notes = State(initialValue: gym.notes)
        _isCurrent = State(initialValue: gym.isCurrent)
    }

    var body: some View {
        InlineRecordShell(
            title: name.isEmpty ? "健身房记录" : name,
            titleText: isEditable ? $name : nil,
            icon: "building.2",
            isEditable: isEditable,
            saveState: $saveState,
            onSave: save,
            onDelete: { showsDelete = true }
        ) {
            if isEditable {
                TextField("说明", text: $notes, axis: .vertical)
                    .font(.caption)
                    .textFieldStyle(.plain)
                    .lineLimit(1 ... 2)
                Toggle("当前健身房", isOn: $isCurrent)
                    .appToggleStyle()
                    .font(.caption)
                    .disabled(gym.isCurrent)
            } else if !gym.notes.isEmpty {
                Text(gym.notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("删除这个健身房？", isPresented: $showsDelete) {
            Button("删除健身房", role: .destructive, action: deleteRecord)
        }
        .inlineRecordAutosave(
            value: GymAutosaveValue(name: name, notes: notes, isCurrent: isCurrent),
            isEnabled: isEditable,
            state: $saveState,
            save: save
        )
    }

    private func save() -> Bool {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        let normalizedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized != gym.name || normalizedNotes != gym.notes || (isCurrent && !gym.isCurrent) else { return true }
        gym.name = normalized
        gym.notes = normalizedNotes
        if isCurrent {
            StructuredDataStore.activateGym(gym, in: modelContext, save: false)
        }
        do {
            try RecordCorrectionReceipt.record(
                "健身房记录 \(gym.id.uuidString) 已改为 \(normalized)，当前状态 \(gym.isCurrent ? "已选择" : "未选择")",
                sessionID: sourceMessage?.sessionID, recordDate: .now, in: modelContext
            )
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback(refreshing: gym)
            return false
        }
    }

    private func deleteRecord() {
        sourceMessage?.recordManualCorrection("健身房记录 \(gym.id.uuidString) 已由用户删除")
        StructuredDataStore.deleteGym(gym, in: modelContext)
    }
}
