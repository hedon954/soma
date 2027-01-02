import SwiftUI

/// 气泡以 `.equatable()` 挂载：父层每次 body 重算都会带来新的回调闭包，
/// 默认逐字段比较必然失败并重排整条历史。这里只比较决定渲染结果的输入——
/// 消息对象身份与状态 flags；消息内容本身的变化由 SwiftData Observation
/// 在气泡自己的 body 依赖上精确失效，不依赖父层 diff。
struct CoachBubble: View, Equatable {
    let message: CoachMessage
    var isLatestAssistantMessage = false
    var isLive = false
    var isStaged = false
    var canRetry = false
    var showsUserQuestions = false
    var showsSuggestedReads = false
    var visibleFoodProfileDraftKeys: Set<String>?
    var onSuggestedRead: (DeviceCoachRead) async -> Bool = { _ in false }
    var onSuggestionsWillReveal: () -> Void = {}
    var onToolCardExpand: () -> Void = {}
    var onQuestionAnswer: (String, String?, String?) throws -> Bool = { _, _, _ in false }
    var onComposeAnswer: (String) throws -> Bool = { _ in false }
    var onRetry: () -> Void = {}
    var onDiscardPending: (() -> Void)?
    var onFeedbackScroll: (AssistantFeedbackScrollEvent, AssistantFeedbackScrollTarget) -> Void = { _, _ in }
    @State private var showsPendingDeletionConfirmation = false

    static func == (lhs: CoachBubble, rhs: CoachBubble) -> Bool {
        lhs.message === rhs.message
            && lhs.isLatestAssistantMessage == rhs.isLatestAssistantMessage
            && lhs.isLive == rhs.isLive
            && lhs.isStaged == rhs.isStaged
            && lhs.canRetry == rhs.canRetry
            && lhs.showsUserQuestions == rhs.showsUserQuestions
            && lhs.showsSuggestedReads == rhs.showsSuggestedReads
            && lhs.visibleFoodProfileDraftKeys == rhs.visibleFoodProfileDraftKeys
            && (lhs.onDiscardPending == nil) == (rhs.onDiscardPending == nil)
    }

    var body: some View {
        let payload = CoachMessageRenderPayloadCache.payload(for: message)

        HStack(alignment: .top, spacing: 8) {
            if !message.isFromCoach {
                Spacer(minLength: 52)
            }

            VStack(alignment: message.isFromCoach ? .leading : .trailing, spacing: 7) {
                if let label = message.recordType?.recordedLabel {
                    Label(label, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.success)
                }

                if !payload.mediaAttachments.isEmpty {
                    StoredMediaStrip(attachments: payload.mediaAttachments)
                }

                if case let .mealSkip(event)? = message.systemEvent {
                    MealSkipEventCardView(message: message, event: event)
                } else if case let .movementAssessmentOverview(ref)? = message.systemEvent {
                    MovementAssessmentOverviewCard(assessmentID: ref.assessmentID)
                } else if let raw = message.deviceReadKindRaw, let read = DeviceCoachRead(rawValue: raw) {
                    CoachDeviceReadView(read: read, date: message.date)
                } else if message.isFromCoach,
                          !payload.turnItems.isEmpty || isLive
                {
                    if isLive {
                        CoachLiveAgentTurnTranscript(
                            persistedItems: payload.turnItems,
                            preparedSegments: payload.transcriptSegments,
                            persistedItemsWithoutActivity: payload.turnItemsWithoutActivity,
                            preparedSegmentsWithoutActivity: payload
                                .transcriptSegmentsWithoutActivity,
                            sourceMessage: message,
                            isEditable: isLatestAssistantMessage,
                            canRetry: canRetry,
                            onRetry: onRetry
                        )
                    } else {
                        AgentTurnTranscript(
                            items: payload.turnItems,
                            preparedSegments: payload.transcriptSegments,
                            isLive: false,
                            sourceMessage: message,
                            isEditable: isLatestAssistantMessage,
                            canRetry: canRetry,
                            allowsDeferredLoad: true,
                            onRetry: onRetry
                        )
                    }
                } else if !payload.visibleText.isEmpty, !payload.isAutomaticMediaSummary {
                    Group {
                        if message.isFromCoach {
                            CoachResponseView(payload.visibleText)
                        } else {
                            SelectableChatText(
                                content: payload.visibleText,
                                color: .label
                            )
                        }
                    }
                    .padding(.horizontal, message.isFromCoach ? 2 : 12)
                    .padding(.vertical, message.isFromCoach ? 3 : 8)
                    .background {
                        if !message.isFromCoach {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .fill(AppTheme.insetBackground)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                                        .stroke(AppTheme.separator, lineWidth: 0.5)
                                }
                        }
                    }
                }

                if isStaged, !message.isFromCoach {
                    HStack(spacing: 8) {
                        Label("已暂存，等待队首处理", systemImage: "tray.full")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if onDiscardPending != nil {
                            Button(role: .destructive) { showsPendingDeletionConfirmation = true } label: {
                                Image(systemName: "trash")
                                    .frame(
                                        width: AppTheme.minimumTapTarget,
                                        height: AppTheme.minimumTapTarget
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除这条暂存消息")
                        }
                    }
                }

                if showsUserQuestions, let request = payload.userQuestions {
                    CoachUserQuestionsView(
                        request: request,
                        isEnabled: message.agentStatus == .succeeded,
                        onSubmit: onQuestionAnswer,
                        onCompose: onComposeAnswer
                    )
                }
                ForEach(payload.toolCards) { card in
                    CoachToolCardView(card: card, message: message, isEditable: isLatestAssistantMessage && !isLive, onExpand: onToolCardExpand)
                }
                if let draft = payload.scheduleDraft {
                    CoachScheduleDraftCard(payload: draft)
                }
                let visibleDrafts = payload.foodProfileDrafts.filter { draft in
                    visibleFoodProfileDraftKeys?.contains(draft.variantIdentityKey) ?? true
                }
                if !visibleDrafts.isEmpty {
                    ForEach(visibleDrafts) { draft in
                        CoachFoodProfileDraftCard(payload: draft)
                    }
                }
                if message.isFromCoach, !isLive, let corrections = message.manualCorrectionSummary {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("我已按你的编辑更新记录。", systemImage: "checkmark.circle")
                            .font(.subheadline.weight(.medium))
                        Text(corrections).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("coach-record-correction")
                }
                if showsSuggestedReads, message.agentStatus == .succeeded, !isLive,
                   payload.userQuestions == nil, Calendar.current.isDateInToday(message.date)
                {
                    let types = producedRecordTypes(payload.transcriptSegments)
                    if !types.isEmpty {
                        CoachSuggestedReads(
                            recordedFood: types.contains(ConversationIntent.meal.rawValue),
                            recordedWorkout: types.contains(ConversationIntent.workout.rawValue),
                            date: message.date,
                            submit: onSuggestedRead,
                            onWillReveal: onSuggestionsWillReveal
                        )
                    }
                }
                metaLine
            }

            if message.isFromCoach {
                Spacer(minLength: 32)
            }
        }
        .frame(maxWidth: .infinity)
        .confirmationDialog("删除这条暂存消息？", isPresented: $showsPendingDeletionConfirmation, titleVisibility: .visible) {
            Button("删除", role: .destructive) { onDiscardPending?() }
        } message: {
            Text("这条消息会从对话中移除，已保存的记录及其附件会保留。")
        }
    }

    private func producedRecordTypes(_ segments: [AgentTurnTranscriptSegment]) -> Set<String> {
        var types: Set<String> = []
        for segment in segments {
            if case let .record(reference) = segment {
                types.insert(reference.recordType)
            }
        }
        return types
    }

    /// PRD 033：时间与位置合并成一行 caption，位置不再单独占一个胶囊。
    @ViewBuilder
    private var metaLine: some View {
        let content = ChatMessageMetaLine.make(
            date: message.date,
            locationName: CoachMessageRenderPayloadCache
                .payload(for: message)
                .location?
                .displayName,
            isFromCoach: message.isFromCoach
        )
        if message.isFromCoach, isLive || message.isSystemEventMessage {
            AssistantLiveMetadataLine(
                timestamp: content.text,
                timestampAccessibilityLabel: content.accessibilityLabel
            )
        } else if message.isFromCoach {
            AssistantFeedbackButton(
                messageID: message.id,
                traceID: message.agentTraceID,
                timestamp: content.text,
                timestampAccessibilityLabel: content.accessibilityLabel,
                onScrollEvent: onFeedbackScroll
            )
        } else {
            Text(content.text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel(content.accessibilityLabel)
                .frame(
                    maxWidth: .infinity,
                    alignment: metaLineAlignment
                )
        }
    }

    private var metaLineAlignment: Alignment {
        switch ChatMessageMetaLine.horizontalAlignment(
            isFromCoach: message.isFromCoach
        ) {
        case .leading:
            .leading
        case .trailing:
            .trailing
        }
    }
}

private struct AssistantLiveMetadataLine: View {
    let timestamp: String
    let timestampAccessibilityLabel: String

    var body: some View {
        Text(timestamp)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .accessibilityLabel(timestampAccessibilityLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
