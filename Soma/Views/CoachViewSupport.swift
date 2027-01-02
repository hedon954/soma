import SwiftUI

enum CoachSheet: Identifiable {
    case media
    case pendingQueue
    case webSearch

    var id: String {
        switch self {
        case .media:
            "media"
        case .pendingQueue:
            "pending-queue"
        case .webSearch:
            "web-search"
        }
    }
}

/// 教练 Tab 是否为当前选中项。由 RootView 写入布尔环境值，由需要追踪激活态的
/// 局部视图读取，避免让整个教练会话随 Tab 切换重算。
private struct CoachTabIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var coachTabIsActive: Bool {
        get { self[CoachTabIsActiveKey.self] }
        set { self[CoachTabIsActiveKey.self] = newValue }
    }

    var insightsTabIsActive: Bool {
        get { self[InsightsTabIsActiveKey.self] }
        set { self[InsightsTabIsActiveKey.self] = newValue }
    }
}

private struct InsightsTabIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension Notification.Name {
    /// 发送链路发现缺少必需 API Key 时，请求 RootView 打开 LLM 配置 sheet。
    /// 用通知替代逐层闭包，避免教练子树携带每次渲染都变化的入参。
    static let coachRequiresAIConfiguration = Notification.Name(
        "Soma.coachRequiresAIConfiguration"
    )

    static let coachDoubleReselected = Notification.Name(
        "Soma.coachDoubleReselected"
    )

    static let inlineRecordDidSave = Notification.Name(
        "Soma.inlineRecordDidSave"
    )

    static let focusCoachComposer = Notification.Name(
        "Soma.focusCoachComposer"
    )
}

/// 消息尾部滚动的唯一可变 owner。发送、流式增长、回到教练和显式回底都先进入
/// 这里，再由同一 generation 取消旧请求。测量值与 5 Hz 节流不属于界面状态，
/// 因此正文每批增长不会让 Coach 根视图失效。
@MainActor
final class CoachTailScrollCoordinator {
    var followState = CoachTailFollowState()
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var pendingMessageID: UUID?
    var lastScrollAt = Date.distantPast
    var task: Task<Void, Never>?
    private(set) var generation: UInt64 = 0

    var contentFitsViewport: Bool? {
        guard contentHeight > 0, viewportHeight > 0 else { return nil }
        return contentHeight <= viewportHeight + 1
    }

    @discardableResult
    func recordContentHeight(_ height: CGFloat) -> Bool {
        let didGrow = height > contentHeight + 0.5
        contentHeight = height
        return didGrow
    }

    func recordViewportHeight(_ height: CGFloat) {
        viewportHeight = height
    }

    func enqueueMessage(_ messageID: UUID) {
        pendingMessageID = messageID
    }

    func consumePendingMessageID() -> UUID? {
        defer { pendingMessageID = nil }
        return pendingMessageID
    }

    func startRequest(replacingExisting: Bool) -> UInt64? {
        if replacingExisting {
            cancelRequest()
        } else if task != nil {
            return nil
        }
        generation &+= 1
        return generation
    }

    func install(_ task: Task<Void, Never>, generation: UInt64) {
        guard self.generation == generation else {
            task.cancel()
            return
        }
        self.task = task
    }

    func owns(_ generation: UInt64) -> Bool {
        self.generation == generation
    }

    func finish(_ generation: UInt64) {
        guard self.generation == generation else { return }
        task = nil
    }

    func cancelRequest() {
        generation &+= 1
        task?.cancel()
        task = nil
    }
}

@MainActor
final class SessionComposerStore {
    private struct Key: Hashable {
        let session: UUID?
        let space: DataSpace
    }

    private var drafts: [Key: CoachComposerState] = [:]

    func composer(for session: UUID?, space: DataSpace) -> CoachComposerState {
        let key = Key(session: session, space: space)
        if let existing = drafts[key] {
            return existing
        }
        drafts = drafts.filter { !$0.value.draft.isEmpty || !$0.value.attachments.isEmpty }
        let composer = CoachComposerState()
        drafts[key] = composer
        return composer
    }
}

/// 输入区的全部可变状态。会话页只持有引用、在事件回调里读写，
/// 绝不在 body 里读取任何字段；`CoachComposer` 经 `@Bindable` 成为
/// 唯一的渲染消费者。打字与听写因此只重渲染输入区，不再让消息列表、
/// 投影和 toolbar 随每个字符失效。
@MainActor
@Observable
final class CoachComposerState {
    var draft = "" {
        didSet {
            if draft.isEmpty {
                mealBackfill = nil
            }
        }
    }

    private(set) var mealBackfill: MealBackfillTarget?
    var attachments: [PendingAttachment] = []
    var useLocalForNextMessage = false
    var selectedShortcutID: String?
    var autofilledPrompt: String?
    var selectedExerciseSuggestion: ExerciseInputSuggestion?
    var isPersistingSubmission = false
    var focusRequest = UUID()
    var focusesAfterMount = false
    var dismissRequest = UUID()
    /// 语音服务只在用户第一次点麦克风时创建。
    var speechInput: SpeechInputService?
    /// 未确认听写片段。写在 Composer 上，避免嵌套 Observable 不刷新输入框。
    var liveSpeechPreview = ""

    var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func requestFocus() {
        focusRequest = UUID()
    }

    func prepareMealBackfill(_ target: MealBackfillTarget) {
        if !draft.hasPrefix(target.prompt) {
            draft = target.prompt + (draft.isEmpty ? "" : "\n" + draft)
        }
        mealBackfill = target
        selectedExerciseSuggestion = nil
        selectedShortcutID = nil
        autofilledPrompt = nil
        focusesAfterMount = true
        requestFocus()
    }

    func dismissKeyboard() {
        dismissRequest = UUID()
    }

    /// 发送被接受后的收口：清空草稿与选择，收起键盘。
    func clearAfterSubmission() {
        stopVoice()
        draft = ""
        attachments = []
        useLocalForNextMessage = false
        selectedExerciseSuggestion = nil
        selectedShortcutID = nil
        autofilledPrompt = nil
        dismissKeyboard()
    }

    /// 切换 Session 前的收口：不保留上一个会话的草稿、附件和语音。
    func prepareForSessionChange() {
        stopVoice()
        draft = ""
        attachments = []
        useLocalForNextMessage = false
        dismissKeyboard()
    }

    func appendPickedMedia(_ media: [PickedMedia]) {
        let available = max(
            MediaPicker.maximumSelectionCount - attachments.count,
            0
        )
        attachments.append(
            contentsOf: media.prefix(available).map(PendingAttachment.init)
        )
    }

    func toggleVoice() {
        if let speechInput, speechInput.isListening {
            Task { await speechInput.finish() }
            return
        }
        startSpeech(speechInput ?? SpeechInputService())
    }

    func startSpeech(_ service: SpeechInputService) {
        speechInput = service
        service.start(
            onPreview: { [weak self] text in
                self?.liveSpeechPreview = text
            },
            onCommit: { [weak self] segment, pause in
                self?.liveSpeechPreview = ""
                self?.appendSpeechSegment(segment, pause: pause)
            }
        )
    }

    func stopVoice() {
        liveSpeechPreview = ""
        speechInput?.stop()
    }

    func finishVoice() async {
        await speechInput?.finish()
    }

    func appendSpeechSegment(_ segment: String, pause: TimeInterval = 0) {
        draft = SpeechDraftAppend.append(segment, to: draft, pause: pause)
    }

    func toggleShortcut(_ shortcut: AgentInputShortcut) {
        if selectedShortcutID == shortcut.id {
            if draft == shortcut.suggestedPrompt || draft == autofilledPrompt {
                draft = ""
            }
            selectedShortcutID = nil
            autofilledPrompt = nil
            return
        }
        selectedShortcutID = shortcut.id
        guard trimmedDraft.isEmpty,
              let prompt = shortcut.suggestedPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty
        else {
            return
        }
        draft = prompt
        autofilledPrompt = prompt
    }

    var displayedSpeechDraft: String {
        let preview = liveSpeechPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        guard speechInput?.isListening == true, !preview.isEmpty else {
            return draft
        }
        return SpeechDraftAppend.append(liveSpeechPreview, to: draft, pause: 0)
    }

    func replaceDraftFromSpeechPreview(_ value: String) {
        if value == displayedSpeechDraft {
            return
        }
        draft = value
        liveSpeechPreview = ""
        speechInput?.continueAfterManualEdit()
    }

    /// 草稿一旦偏离所选建议文本，精确快捷记录立即失效，
    /// 发送时不会把旧结构化草稿误配到新文字上。
    func reconcileSelectedSuggestion() {
        guard let selectedExerciseSuggestion else { return }
        if trimmedDraft != selectedExerciseSuggestion.draftText {
            self.selectedExerciseSuggestion = nil
        }
    }
}

/// Tab 显隐只决定是否允许刷新后台建议，不属于界面状态。
/// 使用非 Observation 引用，避免每次回到 Coach 都先触发一次无内容变化的 body。
@MainActor
final class CoachVisibilityState {
    var isVisible = false
    var autoScrollGate = CoachMessageAutoScrollGate()
    var tailMessageID: UUID?
    let tailScroll = CoachTailScrollCoordinator()
    let feedbackScroller = AssistantFeedbackScroller()
}
