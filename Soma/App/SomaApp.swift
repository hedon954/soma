import Observation
import SwiftData
import SwiftUI

enum DataSpace: String, CaseIterable, Identifiable {
    case personal
    case demo

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .personal: "个人数据"
        case .demo: "演示数据"
        }
    }

    var shortTitle: String {
        switch self {
        case .personal: "个人"
        case .demo: "演示"
        }
    }

    var icon: String {
        switch self {
        case .personal: "person.fill"
        case .demo: "sparkles"
        }
    }
}

enum DataMigrationRecovery: Equatable {
    case none
    case clearPersonalOnly
    case clearAllStores
}

@MainActor
@Observable
final class DataSpaceController {
    static let defaultsKey = "data.activeSpace"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isStoredInMemoryOnly: Bool
    @ObservationIgnored private let migrationStoreNames = [
        "default.store",
        "PersonalData.store"
    ]
    @ObservationIgnored private(set) var demoContainer: ModelContainer!
    @ObservationIgnored private(set) var personalContainer: ModelContainer!
    private(set) var activeSpace: DataSpace
    private(set) var migrationState: DataMigrationState
    private(set) var recoveryMode: DataMigrationRecovery = .none
    private(set) var migrationFailureDetail: String?

    init(
        defaults: UserDefaults = .standard,
        isStoredInMemoryOnly: Bool = AppTestRuntime.isRunning
    ) {
        self.defaults = defaults
        self.isStoredInMemoryOnly = isStoredInMemoryOnly
        activeSpace = defaults.string(forKey: Self.defaultsKey)
            .flatMap(DataSpace.init(rawValue:))
            ?? .demo
        migrationState = .pending
        demoContainer = nil
        personalContainer = nil

        // 磁盘容器不在 App 结构体构造期打开：SQLite 预检与双库打开是文件 I/O，
        // 放在首帧之前会拉长「点击图标 → 首帧」。首帧先呈现迁移门，
        // `runLaunchMigration()` 在首帧后经 `ensureContainers()` 异步打开。
        // 测试的内存容器保持同步打开：夹具依赖构造完成即可用。
        guard isStoredInMemoryOnly else { return }
        do {
            let containers = try Self.makeContainers(isStoredInMemoryOnly: true)
            demoContainer = containers.demo
            personalContainer = containers.personal
            migrationState = .ready
        } catch {
            recoveryMode = .clearAllStores
            migrationFailureDetail = SomaMigrationDiagnostics.report(
                error: error,
                context: "无法打开本地数据",
                origin: "DataSpaceController.init",
                isStoredInMemoryOnly: isStoredInMemoryOnly,
                demoContainerPresent: false,
                personalContainerPresent: false
            )
            migrationState = .failed(
                "无法打开本地数据：\(AppErrorMessage.message(for: error, operation: .startup))"
            )
        }
    }

    var activeContainer: ModelContainer {
        guard let container = activeSpace == .demo ? demoContainer : personalContainer else {
            preconditionFailure("迁移完成前不能访问业务数据容器。")
        }
        return container
    }

    func select(_ space: DataSpace) {
        guard activeSpace != space else { return }
        activeSpace = space
        defaults.set(space.rawValue, forKey: Self.defaultsKey)
        Task {
            await ImagePipeline.shared.removeAllCachedImages()
        }
    }

    func toggle() {
        select(activeSpace == .demo ? .personal : .demo)
    }

    func runLaunchMigration() async {
        guard migrationState != .running, migrationState != .ready else { return }
        let performanceInterval = AppPerformance.begin(
            .launchMigration,
            detail: "path=launch"
        )
        var performanceOutcome = "success"
        defer {
            AppPerformance.end(
                performanceInterval,
                detail: "result=\(performanceOutcome)"
            )
        }
        recoveryMode = .none
        migrationState = .running
        migrationFailureDetail = nil
        await Task.yield()
        do {
            try await ensureContainers()
        } catch {
            // 打开失败保持原有恢复语义：允许清空全部库后重试。
            performanceOutcome = "failure"
            recoveryMode = .clearAllStores
            migrationFailureDetail = SomaMigrationDiagnostics.report(
                error: error,
                context: "无法打开本地数据",
                origin: "DataSpaceController.runLaunchMigration",
                isStoredInMemoryOnly: isStoredInMemoryOnly,
                demoContainerPresent: demoContainer != nil,
                personalContainerPresent: personalContainer != nil
            )
            migrationState = .failed(
                "无法打开本地数据：\(AppErrorMessage.message(for: error, operation: .startup))"
            )
            return
        }
        do {
            try SomaDataMigration.migrateIfNeeded(
                container: personalContainer,
                dataSpace: .personal
            )
            try SomaDataMigration.migrateIfNeeded(
                container: demoContainer,
                dataSpace: .demo
            )
            migrationState = .ready
        } catch {
            performanceOutcome = "failure"
            recoveryMode = .clearPersonalOnly
            migrationFailureDetail = SomaMigrationDiagnostics.report(
                error: error,
                context: "迁移失败",
                origin: "DataSpaceController.runLaunchMigration",
                isStoredInMemoryOnly: isStoredInMemoryOnly,
                demoContainerPresent: demoContainer != nil,
                personalContainerPresent: personalContainer != nil
            )
            migrationState = .failed(AppErrorMessage.message(for: error, operation: .startup))
        }
    }

    func recoverWithStoreResetAndRetry(
        clearAllStores: Bool
    ) async {
        guard migrationState != .running, migrationState != .ready else {
            return
        }
        let performanceInterval = AppPerformance.begin(
            .launchMigration,
            detail: clearAllStores ? "path=reset_all" : "path=reset_personal"
        )
        var performanceOutcome = "success"
        defer {
            AppPerformance.end(
                performanceInterval,
                detail: "result=\(performanceOutcome)"
            )
        }
        migrationState = .running
        recoveryMode = .none
        migrationFailureDetail = nil
        await Task.yield()
        do {
            clearStoreFiles(
                clearAll: clearAllStores
            )
            demoContainer = nil
            personalContainer = nil
            try await ensureContainers()
            try SomaDataMigration.migrateIfNeeded(
                container: personalContainer,
                dataSpace: .personal
            )
            try SomaDataMigration.migrateIfNeeded(
                container: demoContainer,
                dataSpace: .demo
            )
            migrationState = .ready
        } catch {
            performanceOutcome = "failure"
            recoveryMode = clearAllStores ? .clearAllStores : .clearPersonalOnly
            migrationFailureDetail = SomaMigrationDiagnostics.report(
                error: error,
                context: "清理后重试失败",
                origin: "DataSpaceController.recoverWithStoreResetAndRetry",
                isStoredInMemoryOnly: isStoredInMemoryOnly,
                demoContainerPresent: demoContainer != nil,
                personalContainerPresent: personalContainer != nil
            )
            migrationState = .failed("清理后重试失败：\(AppErrorMessage.message(for: error, operation: .startup))")
        }
    }

    /// SQLite 预检与双库打开在后台任务执行，迁移门的首帧与主线程
    /// 不被存储 I/O 阻塞；`ModelContainer` 是 `Sendable`，打开后回到
    /// MainActor 赋值。
    private func ensureContainers() async throws {
        guard demoContainer == nil || personalContainer == nil else { return }
        let isStoredInMemoryOnly = isStoredInMemoryOnly
        let worker = Task.detached(priority: .userInitiated) {
            try Self.makeContainers(
                isStoredInMemoryOnly: isStoredInMemoryOnly
            )
        }
        let containers = try await worker.value
        demoContainer = containers.demo
        personalContainer = containers.personal
    }

    private nonisolated static func applicationSupportDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    private func clearStoreFiles(clearAll: Bool) {
        NotificationCenter.default.post(name: .personalDataDidReplace, object: nil)
        let supportDirectory = try? Self.applicationSupportDirectory()
        guard let supportDirectory else { return }

        let backupDirectory = supportDirectory
            .appendingPathComponent(".soma-migration-recovery")
            .appendingPathComponent(
                Self.iso8601DateFormatter.string(from: Date())
            )
        try? FileManager.default.createDirectory(
            at: backupDirectory,
            withIntermediateDirectories: true
        )

        let targetStores = clearAll ? migrationStoreNames : ["PersonalData.store"]
        for baseName in targetStores {
            for candidate in [baseName, "\(baseName)-wal", "\(baseName)-shm"] {
                let candidateURL = supportDirectory.appendingPathComponent(candidate)
                if FileManager.default.fileExists(atPath: candidateURL.path) {
                    let backupURL = backupDirectory.appendingPathComponent(candidate)
                    try? FileManager.default.removeItem(at: backupURL)
                    do {
                        try FileManager.default.moveItem(at: candidateURL, to: backupURL)
                    } catch {
                        try? FileManager.default.removeItem(at: candidateURL)
                    }
                }
            }
        }
    }

    private static let iso8601DateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        formatter.timeZone = .current
        return formatter
    }()

    private nonisolated static func makeContainers(
        isStoredInMemoryOnly: Bool
    ) throws -> (demo: ModelContainer, personal: ModelContainer) {
        if !isStoredInMemoryOnly {
            let support = try applicationSupportDirectory()
            do {
                try SomaStorePreflight.repairProjectionKeysIfNeeded(
                    at: support.appendingPathComponent("default.store")
                )
                try SomaStorePreflight.repairProjectionKeysIfNeeded(
                    at: support.appendingPathComponent("PersonalData.store")
                )
            } catch {
                throw DataMigrationError.stepFailed("打开容器前补齐训练投影键", error)
            }
        }
        let schema = Schema(SomaDataSchema.models)
        let demo = try SomaStoreOpening.makeContainer(
            configurationName: nil,
            schema: schema,
            isStoredInMemoryOnly: isStoredInMemoryOnly,
            stepName: "打开演示数据容器"
        )
        let personal = try SomaStoreOpening.makeContainer(
            configurationName: "PersonalData",
            schema: schema,
            isStoredInMemoryOnly: isStoredInMemoryOnly,
            stepName: "打开个人数据容器"
        )
        return (demo, personal)
    }
}

enum DataMigrationState: Equatable {
    case pending
    case running
    case ready
    case failed(String)
}

@main
struct SomaApp: App { // 组合根：只装配依赖并注入 environment
    @UIApplicationDelegateAdaptor(SomaAppDelegate.self)
    private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var aiService = ScriptedModelFixture.isRequested ? ScriptedModelFixture.makeService() : AIService(
        apiKeyOverride: AgentQuestionFixture.isRequested || LibraryAndMealTestFixture.requestsPhotoSend ? "" : nil
    )
    @State private var dataSpace = DataSpaceController()
    @State private var conversationProcessor = ConversationProcessingService()
    @State private var conversationSessions = ConversationSessionController()
    @State private var locationContext = LocationContextService()
    @State private var captureRouter = SomaCaptureRouter.shared
    @State private var dataManagement = DataManagementCoordinator()
    @State private var workoutRuntime = WorkoutRuntime()
    @State private var movementAssessmentRunner = MovementAssessmentRunner()
    @State private var trainingDayIndex = ScriptedModelFixture.makeTrainingDayScheduler()
    @State private var agentSystemProjection =
        AgentSystemProjectionCoordinator()

    var body: some Scene {
        WindowGroup {
            Group {
                if dataSpace.migrationState == .ready {
                    RootView()
                        .id(dataSpace.activeSpace)
                        .modelContainer(dataSpace.activeContainer)
                } else {
                    DataMigrationGateView()
                }
            }
            .modifier(DailyActivityScope())
            .modifier(TrainingDayIndexScope(scheduler: trainingDayIndex, ai: aiService, dataSpace: dataSpace))
            .environment(aiService)
            .environment(dataSpace)
            .environment(conversationProcessor)
            .environment(conversationSessions)
            .environment(locationContext)
            .environment(captureRouter)
            .environment(dataManagement)
            .environment(workoutRuntime)
            .environment(workoutRuntime.coordinator)
            .environment(workoutRuntime.camera)
            .environment(movementAssessmentRunner)
            .environment(agentSystemProjection)
            .onOpenURL { url in
                captureRouter.route(url)
            }
            .task {
                await dataSpace.runLaunchMigration()
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                // ADR 0083：前台哨兵决定下次启动能否判定"上一次运行被异常终止"。
                switch phase {
                case .active:
                    AppRunSentinel.shared.markForegroundActive()
                case .inactive, .background:
                    AppRunSentinel.shared.markForegroundEnded()
                @unknown default:
                    break
                }
                AppLifecycleDiagnostics.phase(String(describing: phase))
            }
        }
    }
}

private struct DataMigrationGateView: View {
    @Environment(DataSpaceController.self) private var dataSpace

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "externaldrive.badge.timemachine")
                    .font(.system(size: 42))
                    .foregroundStyle(AppTheme.tint)
                    .accessibilityHidden(true)
                Text("正在准备 Soma 数据")
                    .font(.title2.bold())
                switch dataSpace.migrationState {
                case .pending, .running:
                    ProgressView()
                    Text("迁移完成前不会打开记录，也不会继续 Agent 任务。")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                case let .failed(message):
                    Text(message)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    Button("重试迁移") {
                        Task { await dataSpace.runLaunchMigration() }
                    }
                    .appPrimaryButtonStyle()
                    if dataSpace.recoveryMode != .none {
                        Divider()
                        Text("如果迁移仍持续失败，可先清理旧数据库再重试（会清空对应数据）。")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if dataSpace.recoveryMode == .clearPersonalOnly {
                            Button("清空个人数据并重试") {
                                Task {
                                    await dataSpace.recoverWithStoreResetAndRetry(
                                        clearAllStores: false
                                    )
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(AppTheme.warning)
                        } else if dataSpace.recoveryMode == .clearAllStores {
                            Button("清空个人与演示数据并重试") {
                                Task {
                                    await dataSpace.recoverWithStoreResetAndRetry(
                                        clearAllStores: true
                                    )
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(AppTheme.warning)
                        }
                        if dataSpace.recoveryMode == .clearPersonalOnly {
                            Button("清空全部数据并重试") {
                                Task {
                                    await dataSpace.recoverWithStoreResetAndRetry(
                                        clearAllStores: true
                                    )
                                }
                            }
                            .appDestructivePrimaryButtonStyle()
                        }
                    }
                    if let detail = dataSpace.migrationFailureDetail, !detail.isEmpty {
                        Divider()
                        DisclosureGroup("诊断信息") {
                            Text("可选择复制。含训练记录结构样例，不含身体测量、饮食原文和聊天正文。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(detail)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel("迁移诊断报告")
                        }
                    }
                    ShareLink(
                        item: {
                            var exportText = "Soma 数据迁移失败：\(message)"
                            if let detail = dataSpace.migrationFailureDetail,
                               !detail.isEmpty
                            {
                                exportText += "\n\n\(detail)"
                            }
                            return exportText
                        }(),
                        subject: Text("Soma 数据迁移诊断")
                    ) {
                        Label("导出诊断", systemImage: "square.and.arrow.up")
                    }
                case .ready:
                    EmptyView()
                }
            }
            .padding(32)
        }
        .accessibilityElement(children: .contain)
    }
}
