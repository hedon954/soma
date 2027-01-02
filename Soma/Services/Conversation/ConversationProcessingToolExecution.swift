import Foundation

@MainActor
extension ConversationProcessingService {
    func executeAgentTool(
        _ call: AgentToolCall,
        turnID: UUID,
        userMessage: CoachMessage,
        sourceDate: Date,
        mediaAttachments: [MediaAttachmentReference],
        preferredGymID: UUID?,
        context: ConversationProcessingContext
    ) async throws -> AgentToolResult {
        if call.name == .getDailyEnergy {
            do {
                return try await AgentDailyEnergyRead.load(in: context.modelContext.container)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .failure("进展日账暂时无法读取，可稍后重试。", code: "energy_unavailable")
            }
        }
        if call.name == .webSearch {
            let continuation = AgentTurnContinuationBuilder.job(turnID: turnID, in: context.modelContext)?.continuation
            return try await context.ai.webSearch.execute(query: call.arguments.query, turnID: turnID, followsConsentPrompt: continuation?.followsWebSearchConsent == true)
        }
        if call.name == .submitFeedback {
            return try await AgentMutationStore.executeAsync(
                call,
                turnID: turnID,
                in: context.modelContext
            ) {
                try await AgentFeedbackTool.submit(
                    id: turnID,
                    sourceText: userMessage.text,
                    mediaAttachments: mediaAttachments
                )
            }
        }

        let job = AgentTurnContinuationBuilder.job(turnID: turnID, in: context.modelContext)
        let continuation = job?.continuation
        let zone = job?.businessTimeZone ?? context.session.businessTimeZone
        let mediaAttachments = continuation?.media(for: call, current: mediaAttachments) ?? mediaAttachments
        return AgentTimestamp.$timeZone.withValue(zone) { AgentMutationStore.execute(
            call,
            turnID: turnID,
            in: context.modelContext
        ) {
            ConversationRecorder.executeAgentTool(
                call,
                sourceText: continuation?.sourceText(current: userMessage.text) ?? userMessage.text,
                sourceDate: sourceDate,
                sourceSessionID: context.session.id,
                sourceTurnID: turnID,
                mediaKind: mediaAttachments.first?.kind ?? .none,
                mediaPath: mediaAttachments.first?.path,
                mediaAttachments: mediaAttachments,
                preferredGymID: preferredGymID,
                in: context.modelContext
            )
        } }
    }
}
