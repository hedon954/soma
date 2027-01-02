import Foundation
import SwiftOpenAI

/// 0.0.43 起新增工具的描述与参数。
enum AgentExtendedToolSchema {
    static func description(_ name: AgentToolName) -> String {
        switch name {
        case .mergeMeals:
            "把多条饮食记录一次合并成一条。菜品、营养、附件和备注由本机原样搬运，被并入的记录同时删除，失败则全部不变。"
                + "用户表示几条记录是同一餐时直接调用，不要再确认，也不要用 update_meal 加 delete_meal 代替；分不清是哪几条时先问。"
        case .getMemories:
            "读取用户以前纠正过你的理解。处理请求前先看上下文的教练记忆目录，只要有相关条目就先调用本工具，再搜索、判断或写入。用户这次说得明确且与记忆不同时以这次为准，直接执行，不必确认。上下文没有该目录时说明没有记忆，不要调用。memory_ids 与 query 二选一。"
        case .saveMemory:
            "记住用户对你理解方式的纠正，供以后沿用。用户纠正了你，且这条纠正在别的日子仍然适用时（个人叫法、某类食物算哪餐、记录习惯），先完成这次纠正，再调用本工具。一次性口误、手滑不记。目录里已有同一件事就传 memory_id 更新。"
        case .deleteMemory:
            "用户要求忘掉某条记忆时删除它。"
        case .showDailyMeals:
            "向用户展示某一天的全天饮食卡片，列出每餐时间、餐次、内容和热量，用户可以直接修改。用户想看看某天吃了什么、或想查看合并修改后的全天结果时调用。只是你自己需要数据来分析或回答问题时用 list_meals，不要调用本工具。调用后用一句话回应即可，不必复述卡片内容。"
        default: ""
        }
    }

    static func parameters(_ name: AgentToolName) -> JSONSchema {
        switch name {
        case .mergeMeals:
            object([
                "target_record_id": integer("保留的饮食记录 Int64 ID，结果默认沿用它的日期和餐次"),
                "source_record_ids": array(integer("被并入的饮食记录 Int64 ID"), "1 到 10 个，不含目标记录"),
                "title": string("可选的合并后餐名；省略时按菜品生成"),
                "meal_type": string("可选的合并后餐次", values: MealType.allCases.map(\.rawValue)),
                "occurred_at": string("可选的合并后发生时间，带时区 ISO-8601")
            ], required: ["target_record_id", "source_record_ids"])
        case .getMemories:
            object([
                "memory_ids": array(integer("目录中 # 后的 memory_id"), "最多 5 个"),
                "query": string("仅在目录注明有未列出的记忆时使用的关键词"),
                "include_evidence": boolean("是否附带当时的原话和纠正经过，默认 false"),
                "cursor": string("上一页返回的 next_cursor")
            ])
        case .saveMemory:
            object([
                "memory_id": integer("更新已有记忆时传入；新建时省略"),
                "topic": string("简短主题，最多 20 字，如「拉船指哪个动作」"),
                "when_to_use": string("以后遇到什么情况要用，最多 40 字"),
                "conclusion": string("以后该怎么理解或处理，写明具体名称，最多 150 字"),
                "user_quote": string("用户纠正时的原话"),
                "previous_understanding": string("你原来的理解"),
                "corrected_result": string("这次纠正后的结果"),
                "record_type": string("可选，相关记录类型", values: CoachMemoryRecordType.allCases.map(\.rawValue)),
                "record_id": integer("可选，相关记录 ID；exercise 填 exercise_id")
            ], required: ["conclusion", "user_quote", "corrected_result"])
        case .deleteMemory:
            object(["memory_id": integer("要删除的 memory_id")], required: ["memory_id"])
        case .showDailyMeals:
            object(["date": string("yyyy-MM-dd；省略为当前业务日")])
        default: object([:])
        }
    }

    private static func object(_ properties: [String: JSONSchema], required: [String] = []) -> JSONSchema {
        JSONSchema(type: .object, properties: properties, required: required.isEmpty ? nil : required, additionalProperties: false)
    }

    private static func string(_ description: String, values: [String]? = nil) -> JSONSchema {
        JSONSchema(type: .string, description: description, enum: values)
    }

    private static func boolean(_ description: String) -> JSONSchema {
        JSONSchema(type: .boolean, description: description)
    }

    private static func integer(_ description: String) -> JSONSchema {
        JSONSchema(type: .integer, description: "\(description)。请传 JSON integer，不要加引号或单位")
    }

    private static func array(_ items: JSONSchema, _ description: String) -> JSONSchema {
        JSONSchema(type: .array, description: description, items: items)
    }
}
