import Foundation

/// ADR 0180：由工具结果触发、内容取自本机的聊天卡片。
enum CoachToolCard: Equatable, Identifiable, Sendable {
    case dailyMeals(DailyMealsCardPayload)
    case trainingDay(TrainingDayCardPayload)

    var id: String {
        switch self {
        case let .dailyMeals(payload): "meals-\(payload.date)"
        case let .trainingDay(payload): "training-\(payload.date)"
        }
    }

    private static let codes = [DailyMealsCardPayload.code, TrainingDayCardPayload.code]

    static func from(_ item: AgentTurnItem) -> CoachToolCard? {
        guard item.kind == .tool, item.status == .succeeded, let output = item.output,
              codes.contains(where: output.contains),
              let result = try? JSONDecoder().decode(AgentToolResult.self, from: Data(output.utf8)), result.ok
        else { return nil }
        switch result.code {
        case DailyMealsCardPayload.code: return result.decodedData(DailyMealsCardPayload.self).map(CoachToolCard.dailyMeals)
        case TrainingDayCardPayload.code: return result.decodedData(TrainingDayCardPayload.self).map(CoachToolCard.trainingDay)
        default: return nil
        }
    }

    /// 同一对象只保留最后一次。
    static func cards(in items: [AgentTurnItem]) -> [CoachToolCard] {
        var seen = Set<String>()
        return items.reversed().compactMap(from).filter { seen.insert($0.id).inserted }.reversed()
    }
}

extension AgentToolResult {
    func decodedData<T: Decodable>(_ type: T.Type) -> T? {
        guard let data, let encoded = try? JSONEncoder().encode(data) else { return nil }
        return try? JSONDecoder().decode(type, from: encoded)
    }
}

extension AgentJSONValue {
    static func encoding(_ value: some Encodable) -> AgentJSONValue? {
        (try? JSONEncoder().encode(value)).flatMap { try? JSONDecoder().decode(AgentJSONValue.self, from: $0) }
    }
}
