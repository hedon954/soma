import Foundation

/// 从当前回复的已成功 Tool 输出中提取涉及的动作库 `exercise_id`（按出现顺序去重并限流），
/// 用于在教练回复下方挂载离线本地动作预览卡（#28 第一步），不依赖模型注入任意链接。
enum AgentTurnExerciseReferences {
    static func extract(from items: [AgentTurnItem], maxCount: Int = 3) -> [Int64] {
        guard maxCount > 0 else { return [] }
        var seen = Set<Int64>()
        var result: [Int64] = []

        for item in items where item.kind == .tool && item.status == .succeeded {
            guard let output = item.output,
                  let data = output.data(using: .utf8),
                  let toolResult = try? JSONDecoder().decode(AgentToolResult.self, from: data),
                  toolResult.ok,
                  let payload = toolResult.data
            else {
                continue
            }
            for id in exerciseIDs(in: payload) where id > 0 && seen.insert(id).inserted {
                result.append(id)
                if result.count >= maxCount {
                    return result
                }
            }
        }
        return result
    }

    private static func exerciseIDs(in value: AgentJSONValue) -> [Int64] {
        guard case let .object(dict) = value else { return [] }
        var ids: [Int64] = []
        if let direct = integerValue(dict["exercise_id"]) {
            ids.append(direct)
        }
        if case let .array(items)? = dict["items"] {
            for element in items {
                guard case let .object(itemDict) = element else { continue }
                // For search_exercises, prefer canonical / alias matches; still include top related when needed.
                if let id = integerValue(itemDict["exercise_id"]) {
                    ids.append(id)
                }
            }
        }
        return ids
    }

    private static func integerValue(_ value: AgentJSONValue?) -> Int64? {
        guard case let .number(number)? = value, number.isFinite else { return nil }
        let rounded = Int64(number)
        return Double(rounded) == number ? rounded : nil
    }
}
