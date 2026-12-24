import SwiftUI

struct HealthActivitySettingsView: View {
    @Environment(DailyActivitySyncCoordinator.self) private var activity
    @Environment(BodyMassSyncCoordinator.self) private var bodyMass
    @Environment(DataSpaceController.self) private var dataSpace

    var body: some View {
        Form {
            Section {
                Text("读取每日步数、步行与跑步距离、活动消耗、训练的类型/时间/活动能量，以及体重与体脂率。每日三项覆盖为一条运动记录；体重与体脂各自写入本地体重记录并保留最初来源，不会因同日自动合并。训练依据用于避免跑步与步数重复计算。")
                Text("记录与来源信息仅保存在本机。健康导入的日活动、体重与体脂不发送给教练模型批量历史，也不进入备份与导出；最新体重仍供本机计算。")
            } header: { Text("读取范围") }
                .listRowBackground(AppTheme.cardBackground)

            Section {
                if dataSpace.activeSpace == .demo {
                    Text("演示空间使用虚构数据。切换到个人空间后可连接 Apple 健康。")
                } else if activity.needsCleanup {
                    Button("重试断开") { Task { await activity.disconnect() } }
                        .frame(minHeight: 44)
                } else if activity.isEnabled {
                    Label("已启用读取", systemImage: "checkmark.circle")
                    if !activity.hasRequestedTrainingAccess {
                        Button("允许读取训练") { Task { await activity.connect() } }
                            .disabled(activity.isConnecting)
                            .frame(minHeight: 44)
                    }
                    Button("重新读取") {
                        activity.refresh()
                        bodyMass.refresh()
                    }
                    .frame(minHeight: 44)
                    Button("补充健康读取权限") {
                        Task {
                            await activity.connect()
                            bodyMass.refresh()
                        }
                    }
                    .disabled(activity.isConnecting)
                    .frame(minHeight: 44)
                    Text("新增体脂等读取项后，已连接用户需再次授权。系统可能不弹窗；也可在「健康 → 个人资料 → App → Soma」中开启。本 App 无法区分未允许读取与暂无样本。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("断开连接", role: .destructive) {
                        Task { await activity.disconnect() }
                    }.frame(minHeight: 44)
                        .accessibilityIdentifier("health-disconnect")
                } else {
                    Button {
                        Task {
                            await activity.connect()
                            bodyMass.refresh()
                        }
                    } label: {
                        HStack {
                            Text(activity.isConnecting ? "正在连接…" : "连接 Apple 健康")
                            Spacer()
                            if activity.isConnecting {
                                ProgressView()
                            }
                        }.frame(minHeight: 44)
                    }
                    .disabled(activity.isConnecting || !activity.isPrepared || !activity.isAvailable)
                    .accessibilityIdentifier("health-connect")
                    if !activity.isAvailable {
                        Text("此设备无法使用 Apple 健康。")
                    }
                }
                if let error = activity.errorMessage {
                    Text(error)
                }
            } header: { Text("连接") }
                .listRowBackground(AppTheme.cardBackground)

            if activity.isEnabled || dataSpace.activeSpace == .demo {
                Section {
                    ForEach(activity.visibleSourceOptions) { option in
                        Button {
                            activity.setSourcePreference(option)
                        } label: {
                            HStack(spacing: 12) {
                                DailyActivitySourceIcon(kind: .init(option), size: 24)
                                Text(option.title)
                                    .foregroundStyle(AppTheme.accent)
                                Spacer()
                                if activity.sourcePreference == option {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppTheme.accent)
                                }
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("daily-activity-source-\(option.rawValue)")
                    }
                    Text(sourceFooter)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: { Text("日活动数据源") }
                    .listRowBackground(AppTheme.cardBackground)
            }

            Section {
                NavigationLink {
                    DailyActivityHistoryView()
                } label: {
                    Label("日常活动记录", systemImage: "figure.walk")
                }
                .accessibilityIdentifier("daily-activity-history")
            } header: { Text("记录") }
                .listRowBackground(AppTheme.cardBackground)

            Section {
                Text("先在 COROS App 的第三方应用中开启 Apple 健康同步，并允许写入这三项。Soma 只读取 Apple 健康，不要求额外授权 COROS。")
                Text("连接后，每次打开 Soma 或回到前台都会重新读取每日汇总并覆盖旧值，不累加历次同步结果。")
                Text("连接 Apple 健康后，Soma 在个人空间打开或回到前台时读取体重和体脂。前台使用期间收到 Apple 健康的数据变更通知也会刷新。想立即查看，可点“重新读取”。")
                Text("体重和体脂仅采用 Keep 和 Apple 健康 App 手动录入的数据。")
                Text("今日数据可能因手表同步链路略旧；多数时候不必为查看 Soma 专门打开 COROS。")
                Text("暂无数据也可能是未允许读取。可在 Apple 健康的个人资料 → App → Soma 中调整访问；断开后停止同步，已同步的运动记录保留。")
            } header: { Text("同步与访问") }
                .listRowBackground(AppTheme.cardBackground)
        }
        .foregroundStyle(AppTheme.accent)
        .scrollContentBackground(.hidden)
        .appPageBackground()
        .navigationTitle("Apple 健康")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var sourceFooter: String {
        if activity.hasCOROSSamples {
            return "默认跟 Apple 健康系统汇总。可选 COROS 整包或步数更大者；步数、距离、卡路里始终同源，不跨源混拼。"
        }
        return "默认跟 Apple 健康系统汇总。健康库出现 COROS 来源样本后，将显示 COROS 选项。"
    }
}
