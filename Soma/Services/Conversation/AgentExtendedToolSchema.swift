import Foundation
import SwiftOpenAI

/// 0.0.43 起新增工具的描述与参数。
enum AgentExtendedToolSchema {
    static func description(_ name: AgentToolName) -> String {
        switch name {
        case .mergeMeals:
            "把多条饮食记录一次合并成一条。菜品、营养、附件和备注由本机原样搬运，被并入的记录同时删除，失败则全部不变。"
                + "用户表示几条记录是同一餐时直接调用，不要再确认，也不要用 update_meal 加 delete_meal 代替；分不清是哪几条时先问。"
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
        default: object([:])
        }
    }

    private static func object(_ properties: [String: JSONSchema], required: [String] = []) -> JSONSchema {
        JSONSchema(type: .object, properties: properties, required: required.isEmpty ? nil : required, additionalProperties: false)
    }

    private static func string(_ description: String, values: [String]? = nil) -> JSONSchema {
        JSONSchema(type: .string, description: description, enum: values)
    }

    private static func integer(_ description: String) -> JSONSchema {
        JSONSchema(type: .integer, description: "\(description)。请传 JSON integer，不要加引号或单位")
    }

    private static func array(_ items: JSONSchema, _ description: String) -> JSONSchema {
        JSONSchema(type: .array, description: description, items: items)
    }
}
