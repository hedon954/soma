import Foundation
import Observation
import SwiftData

extension Notification.Name {
    static let guidedWorkoutDidComplete = Notification.Name("Soma.guidedWorkoutDidComplete")
}

/// ADR 0181：在后台串行生成训练日索引，不占用 AgentJob。
@Observable
@MainActor
final class TrainingDayIndexScheduler {
    struct Progress: Equatable {
        var done: Int
        var total: Int
    }

    static let autoKey = "trainingDayIndex.auto"
    static let sinceKey = "trainingDayIndex.since"
    static let backfillKey = "trainingDayIndex.backfillHandled"
    static let noticeKey = "trainingDayIndex.noticeSeen"

    private(set) var autoEnabled: Bool
    private(set) var backfillHandled: Bool
    private(set) var noticeSeen: Bool
    private(set) var backfill: Progress?
    private(set) var missingDays: [String] = []
    private(set) var working: String?
    private(set) var revision = 0
    private(set) var isAvailable = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let quietPeriod: TimeInterval
    @ObservationIgnored private let retryDelay: TimeInterval
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var complete: TrainingDayIndexGenerator.Completion?
    @ObservationIgnored private var hasKey: @MainActor () -> Bool = { false }
    @ObservationIgnored private var marks: [UUID: TrainingDayReconciliation.Mark] = [:]
    @ObservationIgnored private var windowStart = Date.distantPast
    @ObservationIgnored private var due: [String: Date] = [:]
    @ObservationIgnored private var forced = Set<String>()
    @ObservationIgnored private var overwrite = Set<String>()
    @ObservationIgnored private var backfillQueue: [String] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, quietPeriod: TimeInterval = 600, retryDelay: TimeInterval = 20) {
        self.defaults = defaults
        self.quietPeriod = quietPeriod
        self.retryDelay = retryDelay
        autoEnabled = defaults.object(forKey: Self.autoKey) as? Bool ?? true
        backfillHandled = defaults.bool(forKey: Self.backfillKey)
        noticeSeen = defaults.bool(forKey: Self.noticeKey)
    }

    var offersBackfill: Bool {
        isAvailable && !backfillHandled && backfill == nil && !missingDays.isEmpty
    }

    static func costText(days: Int) -> String {
        let low = Double(days) * 0.0038
        let high = Double(days) * 0.0076
        return high < 0.01 ? "不到 0.01 元" : String(format: "约 %.2f–%.2f 元", max(low, 0.01), high)
    }

    // MARK: - 生命周期

    /// `complete` 为空表示该空间不自动生成（演示空间）。
    func bind(context: ModelContext?, complete: TrainingDayIndexGenerator.Completion?, hasKey: @escaping @MainActor () -> Bool = { true }, now: Date = .now) {
        if context !== self.context || context == nil {
            reset()
            self.context = context
            self.complete = complete
            self.hasKey = hasKey
            if let context, complete != nil {
                windowStart = Calendar.current.date(byAdding: .day, value: -120, to: Calendar.current.startOfDay(for: now)) ?? now
                marks = TrainingDayStore.marks(since: windowStart, in: context)
            }
        }
        refreshAvailability()
        resume(now: now)
    }

    func reset() {
        worker?.cancel()
        timer?.cancel()
        worker = nil
        timer = nil
        context = nil
        complete = nil
        marks = [:]
        due = [:]
        forced = []
        overwrite = []
        backfillQueue = []
        backfill = nil
        working = nil
        missingDays = []
        isAvailable = false
        revision += 1
    }

    private func refreshAvailability() {
        isAvailable = context != nil && complete != nil && hasKey()
    }

    private func resume(now: Date) {
        guard let context, complete != nil else { return }
        let today = TrainingDayKey.key(now)
        let since = defaults.string(forKey: Self.sinceKey) ?? today
        defaults.set(since, forKey: Self.sinceKey)
        let recent = max(since, TrainingDayKey.offset(today, by: -14))
        let window = TrainingDayKey.key(windowStart)
        let indexed = Set(TrainingDayStore.indexes(in: context).map(\.dayKey).filter { $0 >= window })
        reconcile(TrainingDayReconciliation.startupDays(marks: marks, indexed: indexed, since: recent), delay: 0)
        refreshMissing(now: now)
        pump()
    }

    // MARK: - 变更

    func saved(_ notification: Notification) {
        guard let context else { return }
        if ModelContextSaveImpact.affectsTrainingDayIndex(notification, in: context) {
            revision += 1
        }
        guard ModelContextSaveImpact.affectsExerciseLibraryRecents(notification, in: context) else { return }
        revision += 1
        guard complete != nil else { return }
        reconcileChanges()
    }

    func reconcileChanges(now: Date = .now) {
        guard let context else { return }
        let next = TrainingDayStore.marks(since: windowStart, in: context)
        let days = TrainingDayReconciliation.affectedDays(old: marks, new: next)
        marks = next
        guard !days.isEmpty else { return }
        refreshAvailability()
        reconcile(days, delay: quietPeriod)
        refreshMissing(now: now)
        pump()
    }

    func guidedWorkoutCompleted() {
        reconcileChanges()
        for day in due.keys {
            due[day] = .distantPast
        }
        pump()
    }

    private func reconcile(_ days: Set<String>, delay: TimeInterval) {
        guard let context else { return }
        for day in days {
            let workouts = TrainingDayStore.workouts(on: day, in: context)
            let index = TrainingDayStore.index(day, in: context)
            if workouts.isEmpty {
                if let index {
                    context.delete(index)
                }
                due[day] = nil
                continue
            }
            if let index, index.inputFingerprint == TrainingDayStore.fingerprint(workouts), index.status != .pending {
                continue
            }
            guard autoEnabled, isAvailable else { continue }
            if let index {
                index.status = .pending
            } else {
                context.insert(TrainingDayIndex(dayKey: day))
            }
            due[day] = Date.now.addingTimeInterval(delay)
        }
        if context.hasChanges {
            try? context.save()
        }
    }

    private func refreshMissing(now: Date) {
        guard let context else { return }
        let today = TrainingDayKey.key(now)
        let start = TrainingDayKey.offset(today, by: -90)
        let known = Set(TrainingDayStore.indexes(in: context).map(\.dayKey))
        missingDays = Set(marks.values.map(\.day)).filter { $0 >= start && $0 < today && !known.contains($0) }.sorted()
    }

    // MARK: - 用户操作

    func setAutoEnabled(_ enabled: Bool) {
        autoEnabled = enabled
        defaults.set(enabled, forKey: Self.autoKey)
        if enabled {
            refreshAvailability()
            resume(now: .now)
        } else {
            due = due.filter { forced.contains($0.key) }
            if let context {
                for index in TrainingDayStore.indexes(in: context) where index.status == .pending && !forced.contains(index.dayKey) {
                    if index.hasContent {
                        index.status = .ready
                    } else {
                        context.delete(index)
                    }
                }
                try? context.save()
            }
            refreshMissing(now: .now)
        }
    }

    func dismissNotice() {
        noticeSeen = true
        defaults.set(true, forKey: Self.noticeKey)
    }

    func dismissBackfill() {
        backfillHandled = true
        defaults.set(true, forKey: Self.backfillKey)
    }

    func startBackfill() {
        refreshAvailability()
        guard isAvailable, backfill == nil, !missingDays.isEmpty else { return }
        dismissBackfill()
        backfillQueue = missingDays
        backfill = Progress(done: 0, total: missingDays.count)
        pump()
    }

    func cancelBackfill() {
        backfillQueue = []
        backfill = nil
        refreshMissing(now: .now)
    }

    func regenerate(_ day: String, overwrite replacesManual: Bool) {
        refreshAvailability()
        guard isAvailable else { return }
        forced.insert(day)
        if replacesManual {
            overwrite.insert(day)
        }
        due[day] = .distantPast
        pump()
    }

    func isQueued(_ day: String) -> Bool {
        _ = revision
        return working == day || forced.contains(day)
    }

    // MARK: - 串行执行

    private func nextDay() -> (day: String, isBackfill: Bool)? {
        if let ready = due.filter({ $0.value <= .now }).keys.min() {
            due[ready] = nil
            return (ready, false)
        }
        return backfillQueue.isEmpty ? nil : (backfillQueue.removeFirst(), true)
    }

    private func pump() {
        guard worker == nil, let context, let complete else { return }
        timer?.cancel()
        guard let next = nextDay() else {
            if let wake = due.values.min() {
                timer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    self?.pump()
                }
            }
            return
        }
        working = next.day
        worker = Task { [weak self] in
            var current: (day: String, isBackfill: Bool)? = next
            while let item = current, let self, !Task.isCancelled {
                working = item.day
                await run(item.day, in: context, complete: complete)
                guard !Task.isCancelled else { return }
                if item.isBackfill, backfill != nil {
                    backfill?.done += 1
                    if backfillQueue.isEmpty {
                        backfill = nil
                    }
                }
                refreshMissing(now: .now)
                current = nextDay()
            }
            guard let self, !Task.isCancelled else { return }
            worker = nil
            working = nil
            revision += 1
            pump()
        }
    }

    private func run(_ day: String, in context: ModelContext, complete: TrainingDayIndexGenerator.Completion) async {
        let replaces = overwrite.remove(day) != nil
        forced.remove(day)
        for attempt in 0 ... 2 {
            do {
                let outcome = try await TrainingDayIndexGenerator.generate(day: day, overwrite: replaces, in: context, complete: complete)
                if outcome == .stale, due[day] == nil {
                    due[day] = Date.now.addingTimeInterval(quietPeriod)
                }
                return
            } catch {
                guard !Task.isCancelled else { return }
                if attempt < 2 {
                    try? await Task.sleep(for: .seconds(retryDelay * Double(attempt + 1)))
                    guard !Task.isCancelled else { return }
                }
            }
        }
        let index = TrainingDayStore.index(day, in: context) ?? {
            let created = TrainingDayIndex(dayKey: day)
            context.insert(created)
            return created
        }()
        index.status = .failed
        index.inputFingerprint = TrainingDayStore.fingerprint(TrainingDayStore.workouts(on: day, in: context))
        try? context.save()
    }

    func waitUntilIdle() async {
        while let worker {
            await worker.value
        }
    }
}
