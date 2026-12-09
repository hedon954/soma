import Foundation

enum CoachHistoryPaginationPhase: Equatable, Sendable {
    case idle
    case loading(
        requestID: UUID,
        anchorID: UUID,
        previousCount: Int,
        previousFirstID: UUID?
    )
    case exhausted
    case failed(String)
}

enum CoachHistoryPaginationResolution: Equatable, Sendable {
    case none
    case restoreAnchor(UUID)
    case settled
}

/// 可终结的教练历史消息分页状态机（#27）：
/// - 自动上滑分页仍受首屏贴底与手势交互门禁保护；
/// - 手动点按「加载更早的消息」绕过自动门禁，确保随时可响应；
/// - 每次请求绑定唯一 requestID，无进展/到达末页/失败必结算，杜绝永久加载死锁；
/// - 切会话或切数据空间后 reset，旧请求回调全部丢弃。
struct CoachHistoryPaginationState: Equatable, Sendable {
    var phase: CoachHistoryPaginationPhase = .idle

    var isLoading: Bool {
        if case .loading = phase {
            return true
        }
        return false
    }

    var activeRequestID: UUID? {
        if case let .loading(requestID, _, _, _) = phase {
            return requestID
        }
        return nil
    }

    var failureMessage: String? {
        if case let .failed(message) = phase {
            return message
        }
        return nil
    }

    mutating func beginAutomaticLoad(
        didFinishInitialScroll: Bool,
        hasUserInteracted: Bool,
        hasEarlierMessages: Bool,
        firstMessageID: UUID?,
        messageCount: Int
    ) -> UUID? {
        guard didFinishInitialScroll, hasUserInteracted else {
            return nil
        }
        return beginLoad(
            hasEarlierMessages: hasEarlierMessages,
            firstMessageID: firstMessageID,
            messageCount: messageCount
        )
    }

    mutating func beginManualLoad(
        hasEarlierMessages: Bool,
        firstMessageID: UUID?,
        messageCount: Int
    ) -> UUID? {
        beginLoad(
            hasEarlierMessages: hasEarlierMessages,
            firstMessageID: firstMessageID,
            messageCount: messageCount
        )
    }

    private mutating func beginLoad(
        hasEarlierMessages: Bool,
        firstMessageID: UUID?,
        messageCount: Int
    ) -> UUID? {
        guard !isLoading else {
            return nil
        }
        guard hasEarlierMessages else {
            phase = .exhausted
            return nil
        }
        guard let anchorID = firstMessageID else {
            phase = .failed("无法定位当前顶部消息，点此重试")
            return nil
        }
        let requestID = UUID()
        phase = .loading(
            requestID: requestID,
            anchorID: anchorID,
            previousCount: messageCount,
            previousFirstID: firstMessageID
        )
        return requestID
    }

    mutating func resolve(
        requestID: UUID,
        firstMessageID: UUID?,
        messageCount: Int,
        hasEarlierMessages: Bool
    ) -> CoachHistoryPaginationResolution {
        guard case let .loading(activeID, anchorID, previousCount, previousFirstID) = phase,
              activeID == requestID
        else {
            return .none
        }
        if firstMessageID != previousFirstID || messageCount > previousCount {
            phase = hasEarlierMessages ? .idle : .exhausted
            return .restoreAnchor(anchorID)
        }
        if !hasEarlierMessages {
            phase = .exhausted
            return .settled
        }
        phase = .failed("未加载到更早消息，点此重试")
        return .settled
    }

    @discardableResult
    mutating func fail(
        requestID: UUID,
        message: String = "加载失败，点此重试"
    ) -> Bool {
        guard case let .loading(activeID, _, _, _) = phase,
              activeID == requestID
        else {
            return false
        }
        phase = .failed(message)
        return true
    }

    mutating func reset() {
        phase = .idle
    }
}
