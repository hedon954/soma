import SwiftData
import SwiftUI

/// ADR 0158：动作评估独立完整界面。
/// 顶部常驻可折叠 5 步评估计划卡，下方复用 `.workflow` 子 `ConversationSession` 承接
/// 拍前机位问答、异步视频提交与补拍第二组视频对比。
struct MovementAssessmentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AIService.self) private var ai
    @Environment(MovementAssessmentRunner.self) private var runner

    let assessment: MovementAssessment

    @Query private var messages: [CoachMessage]
    @State private var isPlanExpanded = true
    @State private var draftText = ""
    @State private var pendingAttachments: [MediaAttachmentReference] = []
    @State private var showsMediaPicker = false
    @State private var showsDeleteConfirmation = false
    @State private var mediaError: String?

    init(assessment: MovementAssessment) {
        self.assessment = assessment
        let childID = assessment.childSessionID
        _messages = Query(
            filter: #Predicate<CoachMessage> { $0.sessionID == childID },
            sort: [SortDescriptor(\.date)]
        )
    }

    private var isAnalyzingHere: Bool {
        runner.isRunningWorkflow && runner.activeAssessmentID == assessment.id
    }

    var body: some View {
        VStack(spacing: 0) {
            collapsiblePlanHeader
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(AppTheme.pageBackground)

            Divider().overlay(AppTheme.separator)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(messages, id: \.id) { message in
                            CoachBubble(
                                message: message,
                                isLatestAssistantMessage: false,
                                isLive: isAnalyzingHere && message.agentStatus == .running,
                                canRetry: assessment.status == .failed && message.agentStatus == .failed,
                                onRetry: {
                                    runner.retryFailedAssessment(assessment, ai: ai, in: modelContext)
                                }
                            )
                            .id(message.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .onChange(of: messages.count) { _, _ in
                    if let lastID = messages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            Divider().overlay(AppTheme.separator)

            composerBar
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("动作评估 · \(assessment.exerciseName)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if assessment.status == .failed {
                        Button("重试失败步骤", systemImage: "arrow.clockwise") {
                            runner.retryFailedAssessment(assessment, ai: ai, in: modelContext)
                        }
                    }
                    Button("删除本次评估", systemImage: "trash", role: .destructive) {
                        showsDeleteConfirmation = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("评估操作")
            }
        }
        .sheet(isPresented: $showsMediaPicker) {
            MediaPicker(source: .library, allowsVideo: true, selectionLimit: 1) { picked in
                handlePickedMedia(picked)
            }
        }
        .confirmationDialog("删除本次动作评估？", isPresented: $showsDeleteConfirmation, titleVisibility: .visible) {
            Button("删除评估与子会话", role: .destructive) {
                try? runner.deleteAssessment(assessment, in: modelContext)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清理本次评估计划与页内对话记录，不影响你的训练历史。")
        }
        .alert("媒体未添加", isPresented: Binding(get: { mediaError != nil }, set: {
            if !$0 {
                mediaError = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(mediaError ?? "")
        }
    }

    private var collapsiblePlanHeader: some View {
        let steps = assessment.planSteps
        let done = assessment.completedStepCount
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isPlanExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "list.bullet.clipboard")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.trainingAccent)
                    Text("评估计划 · \(done)/\(max(steps.count, 1)) 步")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                    Spacer()
                    Text(assessment.status.displayLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(assessment.status == .failed ? AppTheme.warning : AppTheme.tint)
                    Image(systemName: isPlanExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlanExpanded ? "收起评估计划" : "展开评估计划")

            if isPlanExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(steps) { step in
                        HStack(alignment: .top, spacing: 10) {
                            stepStatusGlyph(step.status)
                                .frame(width: 18, height: 18)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(step.order). \(step.title)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accent)
                                if !step.detail.isEmpty {
                                    Text(step.detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                ProgressView(value: Double(done), total: Double(max(steps.count, 1)))
                    .tint(assessment.status == .completed ? AppTheme.success : AppTheme.trainingAccent)
            }
        }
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

    @ViewBuilder
    private func stepStatusGlyph(_ status: MovementAssessmentStepStatus) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.success)
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .pending:
            Image(systemName: "circle")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.warning)
        }
    }

    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !pendingAttachments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(pendingAttachments) { attachment in
                        HStack(spacing: 6) {
                            Image(systemName: attachment.kind == .video ? "video.fill" : "photo.fill")
                                .font(.caption)
                                .foregroundStyle(AppTheme.trainingAccent)
                            Text(attachment.kind == .video ? "待分析训练视频" : "待发送照片")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accent)
                            Button {
                                pendingAttachments.removeAll { $0.id == attachment.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除附件")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.insetBackground, in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    showsMediaPicker = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppTheme.accent)
                        .frame(minWidth: AppTheme.minimumTapTarget, minHeight: AppTheme.minimumTapTarget)
                }
                .buttonStyle(.plain)
                .disabled(isAnalyzingHere)
                .accessibilityLabel("选择训练视频或照片")

                TextField(
                    assessment.status == .completed
                        ? "继续追问或点 + 发第二组视频对比…"
                        : "问机位、热身，或点 + 选发视频…",
                    text: $draftText,
                    axis: .vertical
                )
                .lineLimit(1 ... 4)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AppTheme.separator, lineWidth: 0.5)
                }

                Button {
                    submit()
                } label: {
                    Image(systemName: isAnalyzingHere ? "hourglass" : "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(canSend ? AppTheme.accent : Color.secondary)
                        .frame(minWidth: AppTheme.minimumTapTarget, minHeight: AppTheme.minimumTapTarget)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("发送到动作评估子会话")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(AppTheme.pageBackground)
    }

    private var canSend: Bool {
        !isAnalyzingHere && (!draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty)
    }

    private func submit() {
        let text = draftText
        let attachments = pendingAttachments
        draftText = ""
        pendingAttachments = []
        if assessment.status == .completed || attachments.contains(where: { $0.kind == .video }) {
            isPlanExpanded = false
        }
        runner.sendSubSessionMessage(
            text: text,
            attachments: attachments,
            assessment: assessment,
            ai: ai,
            in: modelContext
        )
    }

    private func handlePickedMedia(_ picked: [PickedMedia]) {
        for item in picked {
            do {
                switch item {
                case let .image(data):
                    let path = try MediaStore.saveImage(data)
                    pendingAttachments.append(MediaAttachmentReference(kind: .image, path: path))
                case let .video(url):
                    let path = try MediaStore.saveVideo(from: url)
                    pendingAttachments.append(MediaAttachmentReference(kind: .video, path: path))
                }
            } catch {
                mediaError = AppErrorMessage.message(for: error, operation: .save)
            }
        }
    }
}
