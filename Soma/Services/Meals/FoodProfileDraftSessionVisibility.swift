import Foundation

/// 同一会话里，同规格标品确认卡只让最新一条教练消息保持可操作。
enum FoodProfileDraftSessionVisibility {
    struct Occurrence: Equatable, Sendable {
        var messageID: UUID
        var variantIdentityKey: String
    }

    static func visibleKeysByMessageID(
        occurrences: [Occurrence]
    ) -> [UUID: Set<String>] {
        var ownerByKey: [String: UUID] = [:]
        for occurrence in occurrences {
            ownerByKey[occurrence.variantIdentityKey] = occurrence.messageID
        }
        var visible: [UUID: Set<String>] = [:]
        for (key, messageID) in ownerByKey {
            visible[messageID, default: []].insert(key)
        }
        return visible
    }

    static func visibleKeysByMessageID(
        messages: [CoachMessage]
    ) -> [UUID: Set<String>] {
        var occurrences: [Occurrence] = []
        for message in messages where message.isFromCoach {
            for draft in FoodProfileDraftPayload.from(items: message.agentTurnItems) {
                occurrences.append(
                    Occurrence(
                        messageID: message.id,
                        variantIdentityKey: draft.variantIdentityKey
                    )
                )
            }
        }
        return visibleKeysByMessageID(occurrences: occurrences)
    }
}
