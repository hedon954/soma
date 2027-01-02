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
        case .listTrainingDays:
            "按用户自己的训练日类型、标签、性质（regular 常规 / deload 减载）和日期范围查询训练日索引，由近到远返回日期、类型、性质和摘要，并附可用类型。问平时怎么练时传 include_sets=true，一次拿到多天的组次。只供你自己查阅，不展示卡片。"
        case .showTrainingDay:
            "向用户展示某个训练日的对照卡，列出每个动作的重量、次数和组数。用户问上次同类训练练了什么、想对照着决定今天怎么练时调用。用户只问「上次」练了什么、没有限定时，传最近那一天的 date 照实展示，是减载日就指出。"
                + "要对照或参考着安排训练时传 day_type，由本机选出最近一个同类常规日并跳过减载日；都不传则用上下文「今天对照」的类型；那里是未定时，对话里看得出练哪类就传 day_type，看不出就先问用户。"
                + "只是你自己查数据时不要调用。卡片显示在你的回复下方。调用后简短回应，不必复述全部组次，也不要说卡片在哪里。"
        case .saveTrainingArrangement:
            "记下、修改或取消用户的训练安排。一、定下某天或下一次练哪类：用户说了「今天练腿」「明天练背」「下次练胸」「改练肩」，或同意了你提的安排时，传 day_type，教练页的对照入口随之更新。同一天或「下一次」再写一次即覆盖，不用先取消。"
                + "二、跨天安排，例如「下周减载」「这周出差只练徒手」，传 content 和日期。只在用户明确表态时调用；闲聊、询问建议、你自己的推测都不要写。上下文里已有相同安排就不要重复保存。"
        case .webSearch:
            "联网搜索公开网页资料。遇到不熟悉或拿不准的冷门动作、器械、具体品牌商品的营养成分、较新的训练或营养知识，或用户明确要你上网查时调用。日常记录、常见食物估算、你熟知的常识和用户自己的记录不要搜索。一般搜一次就够，每轮最多 3 次。采用结果时在回复里写出站点名。"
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
        case .listTrainingDays:
            object([
                "day_type": string("训练日类型，照抄上下文或 available_types 中的名称"),
                "tag": string("可选标签值"),
                "nature": string("训练性质", values: TrainingDayNature.allCases.map(\.rawValue)),
                "date_from": string("起始日期 yyyy-MM-dd（含）"),
                "date_to": string("结束日期 yyyy-MM-dd（含）"),
                "include_sets": boolean("是否附带每天各动作的组次，默认 false；为 true 时最多 8 天"),
                "limit": integer("最多返回多少天，默认 10，最大 30"),
                "cursor": string("上一页返回的 next_cursor")
            ])
        case .showTrainingDay:
            object([
                "day_type": string("训练日类型，照抄上下文中的名称"),
                "date": string("指定日期 yyyy-MM-dd")
            ])
        case .saveTrainingArrangement:
            object([
                "arrangement_id": integer("修改或取消时传入；新增或覆盖某天的类型时省略"),
                "day_type": string("要练的类型，把用户的说法对应到上下文中的已有类型名并照抄"),
                "content": string("一句话安排内容，最多 100 字；传了 day_type 时省略"),
                "date_from": string("日期 yyyy-MM-dd。传 day_type 时指哪一天练，省略表示「下一次」"),
                "date_to": string("跨天安排的结束日期 yyyy-MM-dd（含）；传 day_type 时省略"),
                "nature": string("安排明确是减载或常规时填写", values: TrainingDayNature.allCases.map(\.rawValue)),
                "cancel": boolean("取消时传 true，并给 arrangement_id；取消某天定下的类型也可只给 date_from")
            ])
        case .webSearch:
            object(["query": string("通用检索词，100 字以内，例如「Pendulum 深蹲机 使用方法」。会发给外部搜索服务，禁止包含姓名、体重身高年龄等身体数据、位置、日期和记录原文")], required: ["query"])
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
