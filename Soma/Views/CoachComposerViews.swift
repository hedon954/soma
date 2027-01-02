import SwiftData
import SwiftUI

/// 输入区是 `CoachComposerState` 的唯一渲染消费者：草稿、附件、语音与
/// 建议选择的每次变化只重渲染这一棵子树，不再让会话页整体失效。
struct CoachComposer: View {
    @Bindable var state: CoachComposerState
    let gyms: [GymProfile]
    let currentGym: GymProfile?
    let suggestionSnapshot: CoachSuggestionSnapshot
    let pendingCount: Int
    let showsExecutionChoice: Bool
    let shortcuts: [AgentInputShortcut]
    let processorIsSending: Bool
    let canInterrupt: Bool
    let onAddMedia: () -> Void
    let onSelectGym: (GymProfile) -> Void
    let onManageGyms: () -> Void
    let onManagePending: () -> Void
    let onSend: () -> Void
    let onInterrupt: () -> Void
    var showsTrainingComparison = false
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @State var focused = false

    var isSending: Bool {
        processorIsSending || state.isPersistingSubmission
    }

    var isListening: Bool {
        state.speechInput?.isListening == true
    }

    private var preferredSuggestionKind: CoachInputSuggestionKind? {
        guard let selectedID = state.selectedShortcutID,
              let shortcut = shortcuts.first(where: { $0.id == selectedID })
        else { return nil }
        switch shortcut.skillID {
        case AgentSkill.nutritionAnalysis.rawValue:
            return .foodProfile
        case AgentSkill.workoutLogging.rawValue:
            return .exercise
        default:
            return nil
        }
    }

    /// 统一在输入区内计算训练动作与常吃标品模糊联想，键入不触达会话页。
    /// 不设硬截断上限，由 `InputSuggestionList(scrollAfter: 5)` 以 `LazyVStack` 控制可视高度。
    var inputSuggestions: [CoachInputSuggestion] {
        CoachInputSuggestionBuilder.suggestions(
            draft: state.draft,
            exercises: suggestionSnapshot.exercises,
            recentCapacities: suggestionSnapshot.recentCapacities,
            foodProfiles: suggestionSnapshot.foodProfiles,
            preferredKind: preferredSuggestionKind,
            limit: nil,
            precomputedCapacities: suggestionSnapshot.latestCapacitiesByExerciseID,
            precomputedFoodNameCounts: suggestionSnapshot.foodCanonicalNameCounts
        )
    }

    /// PRD 087 / ADR 0166：附件条和联想条可以同时显示，附件在上、联想在下。
    /// PRD 037：场馆切换与快捷按钮同属发送前控制，固定在同一个横向滚动行。
    var body: some View {
        let suggestions = inputSuggestions
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                if showsTrainingComparison {
                    CoachTrainingDayEntry()
                }
                composerContextControls
            }

            // ADR 0045：暂存计数常驻在输入区上方，与上下文条互不挤占。
            if pendingCount > 0 {
                PendingQueueBanner(
                    count: pendingCount,
                    onManage: onManagePending
                )
            }

            if !state.attachments.isEmpty {
                AttachmentPreview(
                    attachments: state.attachments,
                    onRemove: { id in
                        state.attachments.removeAll { $0.id == id }
                    }
                )
                .accessibilityIdentifier("coach-attachment-strip")
            }
            if !suggestions.isEmpty {
                InputSuggestionList(
                    items: suggestions.map(Self.suggestionItem),
                    selectionHint: "填入所选训练动作或常吃标品名称",
                    scrollAfter: 5,
                    pageSize: InputSuggestionPagination.defaultPageSize
                ) { item in
                    guard let suggestion = suggestions.first(where: {
                        $0.id == item.id
                    }) else {
                        return
                    }
                    applySuggestion(suggestion)
                }
                .accessibilityIdentifier("coach-suggestion-strip")
            }

            if let speechMessage = state.speechInput?.errorMessage, !isListening {
                Text(speechMessage)
                    .font(.caption)
                    .foregroundStyle(AppTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    composerTextField
                    HStack(spacing: 12) {
                        addMediaButton
                        Spacer(minLength: 8)
                        voiceButton
                        sendControl
                    }
                    .padding(.horizontal, 6)
                }
            } else {
                HStack(alignment: .bottom, spacing: 9) {
                    addMediaButton
                    composerTextField
                    voiceButton
                    sendControl
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(AppTheme.pageBackground)
        .onAppear(perform: seedUITestAttachmentIfNeeded)
        .onChange(of: state.focusRequest) {
            state.focusesAfterMount = false
            focused = true
        }
        .onAppear {
            guard state.focusesAfterMount else { return }
            state.focusesAfterMount = false
            focused = true
        }
        .onChange(of: state.dismissRequest) {
            focused = false
        }
        .onChange(of: isSending) {
            if isSending {
                focused = false
            }
        }
        .onChange(of: state.draft) {
            state.reconcileSelectedSuggestion()
        }
    }

    private func seedUITestAttachmentIfNeeded() {
        #if DEBUG
            guard AppTestRuntime.isRunning,
                  ProcessInfo.processInfo.environment["SOMA_UI_COMPOSER_SEED_ATTACHMENT"] == "1",
                  state.attachments.isEmpty,
                  let url = Bundle.main.url(
                      forResource: "meal-chicken-bowl",
                      withExtension: "jpg"
                  ),
                  let data = try? Data(contentsOf: url)
            else { return }
            state.attachments = [PendingAttachment(kind: .image, imageData: data)]
        #endif
    }

    private func applySuggestion(_ suggestion: CoachInputSuggestion) {
        switch suggestion {
        case let .exercise(item):
            state.draft = item.applying(to: state.draft)
            state.selectedExerciseSuggestion = state.trimmedDraft == item.draftText ? item : nil
        case let .foodProfile(item):
            state.draft = item.applying(to: state.draft)
            state.selectedExerciseSuggestion = nil
        }
        state.requestFocus()
    }

    /// PRD 033 / 037：可见快捷按钮与多场馆切换在一个水平行内，窄屏只滚动不换行。
    var composerContextControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(shortcuts) { shortcut in
                    let isSelected = state.selectedShortcutID == shortcut.id
                    Button {
                        state.toggleShortcut(shortcut)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: shortcut.iconSystemName)
                                .foregroundStyle(
                                    isSelected
                                        ? AppTheme.onAccent
                                        : shortcutColor(shortcut)
                                )
                            Text(shortcut.title)
                                .font(.footnote)
                                .foregroundStyle(
                                    isSelected ? AppTheme.onAccent : AppTheme.accent
                                )
                                .lineLimit(1)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? AppTheme.accentEmphasis : Color.clear,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(isSelected ? Color.clear : AppTheme.separator, lineWidth: 1)
                        }
                        .frame(minWidth: AppTheme.minimumTapTarget, minHeight: AppTheme.minimumTapTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("快捷按钮：\(shortcut.title)")
                    .accessibilityValue(isSelected ? "已选择" : "未选择")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                if gyms.count >= 2 {
                    gymStrip
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity)
    }

    var gymStrip: some View {
        Menu {
            ForEach(gyms) { gym in
                Button {
                    onSelectGym(gym)
                } label: {
                    if gym.id == currentGym?.id {
                        Label(gym.name, systemImage: "checkmark")
                    } else {
                        Text(gym.name)
                    }
                }
            }

            Divider()

            Button {
                onManageGyms()
            } label: {
                Label("管理健身房…", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                Text(currentGym?.name ?? "选择健身房")
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.bold())
                    .foregroundStyle(.tertiary)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                AppTheme.insetBackground,
                in: Capsule()
            )
            .frame(minHeight: AppTheme.minimumTapTarget)
        }
        .accessibilityLabel("当前健身房 \(currentGym?.name ?? "未选择")，点击切换")
    }

    var addMediaButton: some View {
        Button(action: onAddMedia) {
            Image(systemName: "plus")
                .font(.title3.weight(.semibold))
                .frame(width: 36, height: 36)
                .background(AppTheme.insetBackground, in: Circle())
                .frame(
                    width: AppTheme.minimumTapTarget,
                    height: AppTheme.minimumTapTarget
                )
        }
        .disabled(state.attachments.count >= MediaPicker.maximumSelectionCount)
        .accessibilityLabel("添加照片或视频，可多选")
    }

    var composerTextField: some View {
        CoachDraftTextView(
            text: state.displayedSpeechDraft,
            isFocused: $focused,
            onTextChange: state.replaceDraftFromSpeechPreview
        )
        .padding(.vertical, CoachDraftEditor.verticalInset)
        .overlay(alignment: .topLeading) {
            if state.displayedSpeechDraft.isEmpty {
                Text("说点什么，或添加照片与视频…")
                    .font(.body)
                    .foregroundStyle(AppTheme.accent.opacity(0.65))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, CoachDraftEditor.horizontalInset)
                    .padding(.vertical, CoachDraftEditor.verticalInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .background(
            AppTheme.insetBackground,
            in: RoundedRectangle(cornerRadius: 19)
        )
        .onChange(of: isListening) { _, listening in
            if listening {
                focused = false
            }
        }
    }

    var voiceButton: some View {
        Button(action: state.toggleVoice) {
            Image(systemName: isListening ? "waveform" : "mic.fill")
                .font(.body.weight(.semibold))
                .symbolEffect(.pulse, isActive: isListening)
                .frame(width: 36, height: 36)
                .foregroundStyle(isListening ? AppTheme.onAccent : AppTheme.tint)
                .background(
                    isListening ? AppTheme.accentEmphasis : AppTheme.insetBackground,
                    in: Circle()
                )
                .frame(
                    width: AppTheme.minimumTapTarget,
                    height: AppTheme.minimumTapTarget
                )
        }
        .disabled(isSending)
        .accessibilityLabel(isListening ? "停止语音输入" : "开始语音输入")
    }

    static func suggestionItem(
        _ suggestion: CoachInputSuggestion
    ) -> InputSuggestionItem {
        switch suggestion {
        case let .exercise(item):
            InputSuggestionItem(
                id: suggestion.id,
                title: item.draftText,
                detail: item.recentDate.map {
                    "上次 " + $0.formatted(date: .abbreviated, time: .omitted)
                },
                icon: "dumbbell.fill",
                iconColor: AppTheme.trainingAccent
            )
        case let .foodProfile(item):
            InputSuggestionItem(
                id: suggestion.id,
                title: item.canonicalName,
                detail: item.detailLabel,
                icon: "tag.fill",
                iconColor: AppTheme.mealAccent
            )
        }
    }

    /// ADR 0045：任务在途时仍可继续发送，队列按 FIFO 消费。
    var sendDisabled: Bool {
        state.trimmedDraft.isEmpty
            && state.attachments.isEmpty
            && (state.speechInput?.pendingText.isEmpty ?? true)
    }

    var sendLabel: some View {
        let useLocal = state.useLocalForNextMessage
        let foreground = canInterrupt
            ? Color.white
            : (useLocal ? Color.white : AppTheme.onAccent)
        return Group {
            if canInterrupt {
                Image(systemName: "pause.fill")
                    .font(.body.weight(.bold))
            } else if state.isPersistingSubmission {
                ProgressView().tint(foreground)
            } else {
                Image(systemName: useLocal ? "iphone" : "arrow.up")
                    .fontWeight(.bold)
            }
        }
        .frame(width: 40, height: 40)
        .foregroundStyle(foreground)
        .background(
            canInterrupt
                ? AppTheme.vitalAccent
                : (useLocal ? AppTheme.warningEmphasis : AppTheme.accentEmphasis),
            in: Circle()
        )
        .frame(
            width: AppTheme.minimumTapTarget,
            height: AppTheme.minimumTapTarget
        )
    }

    func shortcutColor(_ shortcut: AgentInputShortcut) -> Color {
        switch shortcut.id {
        case "shortcut_nutrition":
            AppTheme.mealAccent
        case "shortcut_workout_log":
            AppTheme.trainingAccent
        case "shortcut_recent_review":
            AppTheme.trendAccent
        default:
            AppTheme.tint
        }
    }

    /// PRD 020：远程执行方式不再常驻输入区，改为发送按钮长按菜单按条覆盖。
    @ViewBuilder
    var sendControl: some View {
        if canInterrupt {
            Button(action: onInterrupt) {
                sendLabel
            }
            .accessibilityLabel("暂停当前处理")
            .accessibilityHint("保留已经完成的步骤，之后可手动重试继续")
        } else if showsExecutionChoice {
            Menu {
                Toggle(isOn: $state.useLocalForNextMessage) {
                    Label("本次仅本机", systemImage: "iphone")
                }
                .appToggleStyle()
            } label: {
                sendLabel
            } primaryAction: {
                onSend()
            }
            .disabled(sendDisabled)
            .accessibilityLabel(
                state.useLocalForNextMessage ? "发送，本次仅本机" : "发送"
            )
            .accessibilityHint("长按选择这条消息是仅在本机执行还是可后台继续")
        } else {
            Button(action: onSend) {
                sendLabel
            }
            .disabled(sendDisabled)
            .accessibilityLabel("发送")
        }
    }
}

/// ADR 0062：输入区只保留计数入口，完整队列操作进入可审查的管理列表。
struct PendingQueueBanner: View {
    let count: Int
    let onManage: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.full")
                .font(.footnote)
                .foregroundStyle(AppTheme.warning)
            Text("\(count) 条待处理，按发送顺序等待")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: onManage) {
                Text("管理")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.tint)
            }
            .accessibilityHint("查看暂存列表并重试或删除")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            AppTheme.warning.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(count) 条消息待处理，按发送顺序等待")
    }
}

struct AttachmentPreview: View {
    let attachments: [PendingAttachment]
    let onRemove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let data = attachment.imageData {
                                PendingImagePreview(id: attachment.id, data: data)
                            } else {
                                ZStack {
                                    Color.black.opacity(0.82)
                                    Image(systemName: "play.fill").foregroundStyle(.white)
                                }
                            }
                        }
                        .frame(width: 64, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 11))

                        Button {
                            onRemove(attachment.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.65))
                        }
                        .offset(x: 5, y: -5)
                        .accessibilityLabel(
                            attachment.kind == .video ? "移除视频" : "移除图片"
                        )
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}
