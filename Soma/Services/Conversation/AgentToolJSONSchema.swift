import Foundation
import SwiftOpenAI

extension AgentToolName {
    var chatTool: ChatCompletionParameters.Tool {
        chatTool(for: schemaVersion)
    }

    func chatTool(for schemaVersion: Int) -> ChatCompletionParameters.Tool {
        ChatCompletionParameters.Tool(function: .init(
            name: rawValue,
            strict: true,
            description: toolDescription,
            parameters: self == .createExercise && schemaVersion == 4 ? exerciseCreateParameters(includesMuscles: false) : advertisedParameters
        ))
    }

    private var toolDescription: String {
        switch self {
        case .mergeMeals: AgentExtendedToolSchema.description(self)
        case .getMemories: AgentExtendedToolSchema.description(self)
        case .saveMemory: AgentExtendedToolSchema.description(self)
        case .deleteMemory: AgentExtendedToolSchema.description(self)
        case .showDailyMeals: AgentExtendedToolSchema.description(self)
        case .listTrainingDays: AgentExtendedToolSchema.description(self)
        case .showTrainingDay: AgentExtendedToolSchema.description(self)
        case .saveTrainingArrangement: AgentExtendedToolSchema.description(self)
        case .webSearch: AgentExtendedToolSchema.description(self)
        case .getDailyEnergy:
            "当用户询问今日摄入、消耗、缺口、剩余额度，或要根据今日记录安排饮食时调用。读取调用当下进展页的单日日账，含分项、目标、缺项。报告原值并区分估算与记录；同一轮先记录或更正时，保存完成后再调用。"
        case .recordEnergyContext:
            "只记录用户明确提供的工作坐/站/走、工时、通勤家务及逐日饮食/训练/携带完整性。不要让用户挑系数，不推测完整性；省略未知项。日期范围最多31日且必须获用户明确确认，生活事实只从范围起日生效，完整性适用于明确范围。可更正同日已有事实；计算留在本机。"
        case .askUserQuestions:
            "需要用户补充事实、选择或确认时提出问题，成功后结束本轮等待回答。每个选项以用户口吻发送；"
                + "默认省略 action：用户回答后会带着原始请求、附件和日期交回给你，由你把原请求做完。"
                + "只有这一次写入调用就能办完整个请求、之后没有任何步骤时才绑定 action。绑定后不会再回到你这里，所以不要绑定搜索或查询工具，确认动作、餐次这类中间选择一律省略 action。"
                + "选项不完整时允许自定义输入。排训练计划时每题必须设置 selection 为 single 或 multiple，"
                + "allows_custom_input 为 true，并且不要绑定 action。"
                + "不要与依赖回答的写入操作同批调用；不要为已授权且事实明确的操作重复确认。"
        case .proposeTrainingSchedule:
            "提交尚未保存的可组合训练计划草稿。每天 contents 可混排 exercise、course、plan。动作直接带逐组参数，不必先建课程；未知参数留空。用户没说开始日就省略。嵌套计划保留休息日，展开最多14天。"
        case .searchExercises:
            "按名称、别名和相近写法召回动作候选。教练记忆目录里有相关条目时，先用 get_memories 读取。返回 exercise_id、规范名、target_kind、laterality、match_kind、主练肌群、别名、要点、已练次数 workout_count 和最近训练日。"
                + "候选只供参考：按器械、姿势、握法判断是否同一动作，候选数量不决定结果。具体变式与候选不同就直接新建；用户说得笼统、分不清指哪一个时才问。"
        case .createExercise:
            "确认是动作库里没有的新动作后批量创建，传完成方式、侧别和肌群受力块 ID。"
                + "只有完全同名才返回已有动作（created=false），本机不会合并近义名称，创建前先查常练动作和搜索候选。用户只是描述了已有动作本来的器械或姿势时复用该动作，不要拼出近义新名字。"
        case .updateExercise:
            "按 Int64 exercise_id 修正动作库里的动作名称、完成方式或侧别；只提交有明确用户或本次训练证据的字段。改名会影响该动作的全部历史记录（数量见 search_exercises 的 workout_count），"
                + "只在用户要修改动作库本身时使用。用户纠正某条训练做的是另一个动作时，改用 update_workout 的 exercise_id。"
        case .archiveExercise:
            "按 Int64 exercise_id 归档动作；已有训练和课程关系保留。"
        case .mergeExercises:
            "把重复动作合并到目标动作，并重绑已有训练与课程关系。"
        case .listWorkouts:
            "按可选日期范围、动作或肌群分页读取训练摘要，返回 exercise_id、肌群与课程信息；支持 cursor 翻页。上下文已注入的近 7 天记录无需重复读取。"
        case .getWorkout:
            "按 Int64 record_id 读取一条训练详情。"
        case .getTrainingSummary:
            "按日期范围确定性统计周期训练天数、全量主/辅/缺标注肌群逻辑组数、近期训练日摘要与活跃计划顺序提示；默认统计截至当前业务日的近 28 天闭区间。不读取健康步数或心率。"
        case .createWorkout:
            "一次创建一条或多条训练。教练记忆目录里有相关条目时，先用 get_memories 读取。必须显式给出 target_kind、laterality 和逐 effort evidence："
                + "组内连续左右交替（如交替划船/弯举）用 alternating，先完一侧再换侧（如分腿蹲）用 both，"
                + "二者均在同一 logical_set_index 下各写 left/right；双侧同时才用 none。"
                + "上下文有「训练日索引」时，判断当天属于哪一类：能判断就在顶层填 day_type（与 workouts 并列），判断不了或是新的一类就省略。"
                + "「N×M组 + K」是 M+1 组，不能把末组并进第 M 组；「共 M 组，末组 K」仍是 M 组。本机不去重：当天已有相同记录且看不出是不是又一次时先问。"
        case .deleteWorkout:
            "删除指定 Int64 训练记录。本机不检查用户措辞，删除后无法恢复。仅在用户确实要删除这条记录时使用；对象不明确先问，意图和对象都明确时直接删除。"
        case .listMeals:
            "按可选日期范围、餐次或关键词分页读取饮食摘要，支持 cursor 翻页与 include_items 直接返回菜品明细；只看概况时上下文已注入的近 7 天记录无需重复读取。"
        case .getMeal:
            "按 Int64 record_id 读取一条饮食详情。"
        case .createMeal:
            "同一条消息里的食物默认写成一条记录的多个菜品，只有用户表达的是不同餐或不同时间才拆开。"
                + "每次调用新增一条记录。教练记忆目录里有相关条目时，先用 get_memories 读取。命中常吃标品的菜品传 food_profile_id，没说用量按 1 份记录，不要追问。"
                + "每个菜品必须给 calories，可以是 0，不能省略；宏量未知仍可省略。"
                + "写入成功后，若本餐有未建档包装标品，同一轮对每一款分别调用 propose_food_profile，全部推荐完成前不要结束。"
                + "纠正、补图或同一餐新视角必须先读取再用 update_meal，不要用本工具代替更新。"
        case .deleteMeal:
            "删除指定 Int64 饮食记录。本机不检查用户措辞，删除后无法恢复。仅在用户确实要删除这条记录时使用；对象不明确先问，意图和对象都明确时直接删除。合并多条饮食用 merge_meals，不要用本工具。"
        case .searchFoodProfiles:
            "按商品名、规格、别名或条码搜索本地常吃标品档案；支持简称、空格分词和带用量的写法（如「金典牛奶」「牛奶 450mL」）。返回 food_profile_id、基准量、单位与营养基准；记录饮食时在菜品里传 food_profile_id 由本机按用量缩放。"
        case .proposeFoodProfile:
            "当餐食中包含带清晰营养标签或固定规格的标品且本地尚未建档时调用，"
                + "在对话流中生成一张一键确认存入卡片（不直接落库）；"
                + "同一餐有多款未建档标品时，对每一款分别调用一次。"
                + "严禁把同餐里的非标品（如散装面包、家常菜）混入。"
                + "跨轮纠正营养表并已更新原餐后，若仍无同规格档案，用最新数值和原图再推荐一次。"
                + "用户只补充每份容量时，沿用原商品名、规格和营养基准，只更新 serving_grams 再推荐一次。"
                + "库中已有同规格档案时不要生成新卡，改用返回的 food_profile_id 调用 update_food_profile。"
                + "所有新建标品必须走本工具由用户点卡片确认。"
        case .updateFoodProfile:
            "按已有 Int64 food_profile_id 更新常吃标品的名称、规格、单份容量、营养基准或封面图；支持传入 source_turn_id 与 source_image_index 直接复用历史会话原图作封面，无需用户重新上传。禁止用于新建标品。已按新容量入账的餐食不要再次缩放。"
        case .listBodyEntries:
            "按可选日期范围读取体重与体态摘要；已预加载的近期记录无需重复读取。"
        case .getBodyEntry:
            "按 Int64 record_id 读取一条身体记录详情。"
        case .createBodyEntry:
            "创建一条新的体重或体态记录；同一轮可多次写入，每次都新增。本机不去重：当天已有相同记录且看不出是不是又一次时先问。不得从外观猜数值。补充已有记录的多角度照片必须先读取再用 update_body。"
        case .deleteBodyEntry:
            "删除指定 Int64 身体记录。本机不检查用户措辞，删除后无法恢复。仅在用户确实要删除这条记录时使用；对象不明确先问，意图和对象都明确时直接删除。"
        case .listPrograms:
            "读取可执行训练课程摘要和可组合训练计划的 schedule_id。"
        case .getProgram:
            "按 Int64 program_id 读取课程概览和独立逐组处方。"
        case .createProgram:
            "创建训练课程；每个动作必须使用有效 Int64 exercise_id，并以独立逐组处方表达左右、次数或时长。若课程由当日已有训练总结而来，必须传入这些记录的 source_workout_record_ids，让本机同时保存一次已完成的课程执行。"
        case .updateProgram:
            "用完整独立逐组处方直接更新已有课程；已开始的 Session 继续使用自己的处方快照。"
        case .archiveProgram:
            "归档训练课程，保留训练历史。"
        case .deleteProgram:
            "永久删除训练课程；仅在当前用户消息明确授权时使用，训练历史保留。"
        case .startProgram:
            "按 Int64 program_id 创建不可变训练 Session 并开始带练。"
        case .loadSkill:
            "按需加载一项专业健身 Skill 的完整 Markdown 指令。可用 Skill：\(AgentSkill.catalogForToolDescription)。"
        case .readSessionMedia:
            "按 turn_id 重新读取当前会话历史消息中的原始图片（用于查看已被压缩进摘要、超出首轮额度或本轮未附带的历史照片）。仅读取当前会话内已保存图片，原图会在下一步推理中提供。"
        case .updateWorkout:
            "按 record_id 更新一条训练。纠正动作时传新的 exercise_id 改绑，target_kind、laterality 按原记录填写，省略 set_entries 即保留原组次，用户没提组次、重量或侧别时直接改绑，不要追问。"
                + "结果返回实际保存的 exercise_name。左右 evidence 与侧别冲突会返回字段错误。"
        case .updateMeal:
            "按 list_meals 或 get_meal 返回的 Int64 record_id 更新一条饮食记录，并把本次新媒体合并到原记录。"
                + "用户纠正食材、餐名或营养估算时优先使用；改用常吃标品数据时在菜品里传 food_profile_id。"
                + "纠正包装营养表后，若该标品尚未建档，同一轮再用 propose_food_profile 给出确认卡。"
                + "把多条饮食合并成一条时用 merge_meals。"
        case .updateBody:
            "按 list_body_entries 或 get_body_entry 返回的 Int64 record_id 更新一条身体记录，并把本次新媒体合并到原记录。不得补写没有证据的指标。"
        case .updateGym:
            """
            新建或更新电子健身房及其可见器械，并把本次用于识别的照片保存到健身房档案。\
            未指定 gym_name 时更新当前健身房。若历史消息明确标记可引用紧邻上一轮的健身房\
            图片，必须传 media_source=recent_gym_turn；不得引用更早或无关媒体。
            """
        case .switchGym:
            "把一个已有健身房设为当前健身房。gym_name 照抄上下文中的完整名称。"
        case .recordPerformanceAnalysis:
            "把用户主动请求的视频复盘保存到指定 Performance。只记录画面可见证据、明确局限和一般训练建议；不得诊断伤病或修改训练事实。"
        case .submitFeedback:
            "向 Soma 维护者提交产品反馈。只有当前用户消息明确要求提交产品反馈时才能调用；发送内容固定为当前消息原文和当前附件，不得用于动作评价、饮食建议、身体观察或一般教练反馈。"
        }
    }

    private var advertisedParameters: JSONSchema {
        let base = toolParameters
        guard AgentTurnContinuation.mediaTools.contains(self), var properties = base.properties else { return base }
        properties["attach_original_media"] = boolean("仅当上下文的澄清续接提示可用、且你确认在继续原请求时传 true，把原请求的附件存到这条记录；其他情况省略")
        if self == .createWorkout {
            properties["day_type"] = string("结合上下文「训练日索引」里各类型的常做动作和肌群，判断这天整体在练哪一类，能判断就照抄已有类型名，放在顶层与 workouts 并列。以实际练的动作为准，不要照搬预计；换了没做过的动作也按练的内容归类。判断不了、属于新的一类或没有索引时省略")
        }
        return object(properties, required: base.required ?? [])
    }

    private var toolParameters: JSONSchema {
        switch self {
        case .mergeMeals: AgentExtendedToolSchema.parameters(self)
        case .getMemories: AgentExtendedToolSchema.parameters(self)
        case .saveMemory: AgentExtendedToolSchema.parameters(self)
        case .deleteMemory: AgentExtendedToolSchema.parameters(self)
        case .showDailyMeals: AgentExtendedToolSchema.parameters(self)
        case .listTrainingDays: AgentExtendedToolSchema.parameters(self)
        case .showTrainingDay: AgentExtendedToolSchema.parameters(self)
        case .saveTrainingArrangement: AgentExtendedToolSchema.parameters(self)
        case .webSearch: AgentExtendedToolSchema.parameters(self)
        case .getDailyEnergy: object([:])
        case .recordEnergyContext: AgentEnergyContextSchema.parameters
        case .askUserQuestions:
            AgentUserQuestionsSchema.parameters
        case .proposeTrainingSchedule:
            object([
                "name": string("计划名称"),
                "anchor_date": string("用户明确说过的开始日，YYYY-MM-DD；没说就省略"),
                "slots": array(
                    object([
                        "kind": string("休息或训练内容", values: ["rest", "training"]),
                        "contents": array(object([
                            "kind": string("内容类型", values: ["exercise", "course", "plan"]),
                            "program_id": integer("course 的课程 Int64 ID"),
                            "schedule_id": integer("plan 的计划 Int64 ID"),
                            "exercises": templateExerciseArrayV3()
                        ], required: ["kind"]), description: "有序内容。exercise 只带一个 exercises 元素；course/plan 只带对应 ID")
                    ], required: ["kind"]),
                    description: "按顺序的天序，至少包含一个动作；rest 不带 contents"
                )
            ], required: ["name", "slots"])
        case .searchExercises:
            object([
                "query": string("动作名称或同义搜索词"),
                "target_kind": string(
                    "完成方式筛选",
                    values: WorkoutTargetKind.allCases.map(\.rawValue)
                ),
                "laterality": string(
                    "侧别筛选：none=双侧同时，alternating=左右交替，both=左右各做，left/right=仅单侧",
                    values: ExerciseLaterality.allCases.map(\.rawValue)
                ),
                "limit": integer("最多返回多少条，默认 10，最大 20")
            ], required: ["query"])
        case .createExercise:
            exerciseCreateParameters(includesMuscles: true)
        case .updateExercise:
            object([
                "exercise_id": integer("要更新的动作 Int64 ID"),
                "exercise_name": string("新的标准动作名称；不改名时省略"),
                "target_kind": string(
                    "修正后的完成方式",
                    values: WorkoutTargetKind.allCases.map(\.rawValue)
                ),
                "laterality": string(
                    "修正后的侧别",
                    values: ExerciseLaterality.allCases.map(\.rawValue)
                )
            ], required: ["exercise_id"])
        case .archiveExercise:
            object([
                "exercise_id": integer("要归档的动作 Int64 ID")
            ], required: ["exercise_id"])
        case .mergeExercises:
            object([
                "exercise_id": integer("要合并并归档的来源动作 Int64 ID"),
                "target_exercise_id": integer("保留的目标动作 Int64 ID")
            ], required: ["exercise_id", "target_exercise_id"])
        case .listWorkouts:
            object([
                "exercise_id": integer("可选动作 Int64 ID。指定时读取此动作历史，包括有据的逐组重量、次数、时长和侧别"),
                "muscle_group": string("可选肌群筛选，接受受力块 ID 或中文肌群名（如 upper-back、背、胸大肌），匹配动作的主要或辅助肌群"),
                "date_from": string("ISO8601 或 yyyy-MM-dd 起始日期（含）"),
                "date_to": string("ISO8601 或 yyyy-MM-dd 结束日期（含）"),
                "sort": string("排序", values: ["newest", "oldest"]),
                "limit": integer("最多返回多少条，默认 10，最大 30"),
                "cursor": string("上一页返回的 next_cursor，用于继续向后翻页")
            ])
        case .listMeals:
            object([
                "date_from": string("ISO8601 或 yyyy-MM-dd 起始日期（含）"),
                "date_to": string("ISO8601 或 yyyy-MM-dd 结束日期（含）"),
                "meal_type": string("可选餐次筛选", values: MealType.allCases.map(\.rawValue)),
                "query": string("可选关键词筛选，按餐名、菜品名或备注不区分大小写匹配"),
                "include_items": boolean("是否直接返回完整菜品明细 items 与宏量信息，默认 false；复用历史餐食时传 true"),
                "sort": string("排序", values: ["newest", "oldest"]),
                "limit": integer("最多返回多少条，默认 10，最大 30"),
                "cursor": string("上一页返回的 next_cursor，用于继续向后翻页")
            ])
        case .listBodyEntries:
            object([
                "date_from": string("ISO8601 或 yyyy-MM-dd 起始日期（含）"),
                "date_to": string("ISO8601 或 yyyy-MM-dd 结束日期（含）"),
                "sort": string("排序", values: ["newest", "oldest"]),
                "limit": integer("最多返回多少条，默认 10，最大 30"),
                "cursor": string("上一页返回的 next_cursor，用于继续向后翻页")
            ])
        case .getWorkout, .getMeal, .getBodyEntry:
            object([
                "record_id": integer("记录 Int64 ID")
            ], required: ["record_id"])
        case .getTrainingSummary:
            object([
                "date_from": string("可选起始日期 yyyy-MM-dd（含）；省略时默认从结束日前推 27 天（共 28 天）"),
                "date_to": string("可选结束日期 yyyy-MM-dd（含）；省略时默认当前会话业务日，严格闭区间")
            ])
        case .deleteWorkout, .deleteMeal, .deleteBodyEntry:
            object([
                "record_id": integer("要删除的记录 Int64 ID")
            ], required: ["record_id"])
        case .searchFoodProfiles:
            object([
                "query": string("商品名、口味规格、别名或条码关键词"),
                "limit": integer("最多返回多少条，默认 10，最大 20")
            ], required: ["query"])
        case .proposeFoodProfile:
            object([
                "canonical_name": string("规范商品名（例如：低脂无乳糖牛奶、瑞幸生椰拿铁）；仅限单个标品，不含同餐非标品"),
                "variant_spec": string("可选规格或口味（例如：220mL盒装、大杯480mL）；同名不同规格必须区分"),
                "aliases": array(string("可选常见口语别名"), description: "便于后续口语复购命中"),
                "reference_amount": number("营养表标示基准量（如 100 或 1），必须大于 0"),
                "reference_unit": string("标示基准单位", values: FoodReferenceUnit.allCases.map(\.rawValue)),
                "serving_grams": number("可选单份/整盒对应的克重或毫升数（如整盒 220mL 填 220），用于按份与按基准换算"),
                "calories": integer("每基准的千卡 kcal（与 kilojoules 二选一；无则省略）"),
                "kilojoules": number("每基准的千焦 kJ；设备自动按 4.184 单次换算为 kcal"),
                "protein": number("每基准蛋白质克数"),
                "carbs": number("每基准碳水化合物克数"),
                "fat": number("每基准脂肪克数"),
                "barcode": string("可选商品条码"),
                "source_turn_id": string("可选历史回合 turn_id（UUID）；当标品照片在更早的回合里时指定该回合 ID 以直接复用原图"),
                "source_image_index": integer("可选 1-based 图片序号；一次发了多张图时，指明哪张图是该标品的实拍图，避免混入其他菜品照片"),
                "note": string("可选备注或营养表说明")
            ], required: ["canonical_name", "reference_amount", "reference_unit"])
        case .updateFoodProfile:
            object([
                "food_profile_id": integer("要更新的已有常吃标品 Int64 ID（从 search_food_profiles 获取）"),
                "canonical_name": string("可选修正后的规范商品名"),
                "variant_spec": string("可选修正后的规格或口味"),
                "aliases": array(string("可选追加别名"), description: "追加便于口语复购命中的别名"),
                "reference_amount": number("可选修正后的营养表基准量，必须大于 0"),
                "reference_unit": string("可选修正后的基准单位", values: FoodReferenceUnit.allCases.map(\.rawValue)),
                "serving_grams": number("可选修正后的单份克重或毫升数"),
                "calories": integer("可选修正后的每基准千卡 kcal"),
                "kilojoules": number("可选每基准千焦 kJ，自动按 4.184 换算为 kcal"),
                "protein": number("可选每基准蛋白质克数"),
                "carbs": number("可选每基准碳水化合物克数"),
                "fat": number("可选每基准脂肪克数"),
                "barcode": string("可选商品条码"),
                "source_turn_id": string("可选历史回合 turn_id（UUID）；无需用户重发图，直接复用该回合已保存原图作为封面"),
                "source_image_index": integer("可选 1-based 图片序号，指定使用本回合或 source_turn_id 中的第几张图作为封面图"),
                "note": string("可选备注")
            ], required: ["food_profile_id"])
        case .loadSkill:
            object(
                ["skill_id": string(
                    "要加载的 Skill ID",
                    values: AgentSkillRegistry.allDescriptors().map(\.id)
                )],
                required: ["skill_id"]
            )
        case .readSessionMedia:
            object(
                [
                    "turn_id": string("要查看的当前会话历史回合 turn_id（UUID 字符串）"),
                    "image_indices": array(
                        integer("1-based 图片序号"),
                        description: "可选；只读取指定序号的图片，省略时读取该回合全部图片"
                    )
                ],
                required: ["turn_id"]
            )
        case .listPrograms:
            object([:])
        case .getProgram:
            object([
                "program_id": integer("训练课程 Int64 ID")
            ], required: ["program_id"])
        case .createWorkout:
            object([
                "workouts": workoutCreateItems()
            ], required: ["workouts"])
        case .createMeal:
            object([
                "occurred_at": string("带时区 ISO-8601 发生时间。事情发生在默认记录时间以外的日期或时刻时必填，只知道日期时沿用默认钟点；否则省略"),
                "meal_type": string("必填，由你判断。优先看用户原话或补餐目标，其次看该用户以往相近钟点吃类似东西记成哪餐、当天已记餐次和食物本身，最后参考钟点；拿不准先问", values: MealType.allCases.map(\.rawValue)),
                "title": string("食物或餐食名称"),
                "calories": integer("估算千卡"),
                "protein": number("蛋白质克数"),
                "carbs": number("碳水克数"),
                "fat": number("脂肪克数"),
                "glycemic_speed": string(
                    "基于食物组成的定性消化吸收速度，不是个体血糖预测",
                    values: MealGlycemicSpeed.allCases.map(\.rawValue)
                ),
                "glycemic_assessment": string("简要说明判断依据与不确定性，不给出血糖峰值或诊断"),
                "recommended_eating_order": string("基于实际可见菜品给出简短食用顺序，用箭头连接；证据不足时省略"),
                "items": mealItemArray(),
                "note": string("估算依据、不确定性或用户原始补充")
            ], required: ["title", "meal_type"])
        case .createBodyEntry:
            object([
                "occurred_at": string("带时区 ISO-8601 发生时间。事情发生在默认记录时间以外的日期或时刻时必填，只知道日期时沿用默认钟点；否则省略"),
                "weight": number("体重 kg。用户没写单位时按斤或 kg 结合最近体重和对话判断后换成 kg，禁止理解成磅；明确写出的单位换算一次。结合近期体重和间隔判断，差距不合常理时，写入前先用 ask_user_questions 列出近期值、候选值和单位请用户确认。"
                    + "疑似少打一位或小数点错位（如近期 70kg 却报「7.2」）也必须先问，不能自行改正后直接写入。"),
                "body_fat": number("明确读到或用户提供的体脂率"),
                "posture_note": string("中性、非诊断的可见体态观察"),
                "safety_note": string("局限性与安全提醒")
            ])
        case .updateWorkout:
            object([
                "record_id": integer("训练记录 Int64 ID"),
                "occurred_at": string("仅在用户明确纠正时间时提供的 ISO-8601 发生时间"),
                "exercise_id": integer("改绑到的动作 Int64 ID；不改动作时省略"),
                "target_kind": string(
                    "本次记录的明确完成方式",
                    values: WorkoutTargetKind.allCases.map(\.rawValue)
                ),
                "laterality": string(
                    "本次记录的明确侧别：none=双侧同时；alternating=左右交替（组内连续交替，无换侧间歇）；both=左右各做（先完一侧再换侧）；left/right=仅单侧",
                    values: ExerciseLaterality.allCases.map(\.rawValue)
                ),
                "set_entries": workoutSetEntries(
                    "替换后的完整有序组；不修改组数据时省略"
                ),
                "rest_seconds": integer("修正后的组间休息秒数"),
                "duration_minutes": integer("修正后的训练时长分钟数"),
                "calories": integer("用户在文字或图片中明确提供的训练消耗 kcal；未提供时省略，由本机 MET 公式重算，不要自行估算"),
                "calories_scope": string("仅按用户明确证据：active 不含静息，gross 含静息；不清楚省略或 unknown，不猜测", values: ["active", "gross", "unknown"]),
                "form_score": integer("有充分视频证据时的动作评分"),
                "intensity": string("有证据的负荷判断"),
                "feedback": string("有证据的动作反馈")
            ], required: ["record_id", "target_kind", "laterality"])
        case .updateMeal:
            object([
                "record_id": integer("饮食记录 Int64 ID"),
                "occurred_at": string("仅在用户明确纠正时间时提供的 ISO-8601 发生时间"),
                "meal_type": string("修正后的餐次；省略则保持不变，改时间不会自动改餐次", values: MealType.allCases.map(\.rawValue)),
                "title": string("修正后的食物或餐食名称"),
                "calories": integer("修正后的估算千卡"),
                "protein": number("修正后的蛋白质克数"),
                "carbs": number("修正后的碳水克数"),
                "fat": number("修正后的脂肪克数"),
                "glycemic_speed": string(
                    "修正后的定性消化吸收速度，不是个体血糖预测",
                    values: MealGlycemicSpeed.allCases.map(\.rawValue)
                ),
                "glycemic_assessment": string("修正后的判断依据与不确定性"),
                "recommended_eating_order": string("修正后的简短食用顺序；证据不足时省略"),
                "items": mealItemArray(),
                "note": string("修正依据、不确定性或用户原始补充")
            ], required: ["record_id"])
        case .updateBody:
            object([
                "record_id": integer("身体记录 Int64 ID"),
                "occurred_at": string("仅在用户明确纠正时间时提供的 ISO-8601 发生时间"),
                "weight": number("体重 kg。用户没写单位时按斤或 kg 结合最近体重和对话判断后换成 kg，禁止理解成磅；明确写出的单位换算一次。结合近期体重和间隔判断，差距不合常理时，写入前先用 ask_user_questions 列出近期值、候选值和单位请用户确认。"
                    + "疑似少打一位或小数点错位（如近期 70kg 却报「7.2」）也必须先问，不能自行改正后直接写入。"),
                "body_fat": number("明确读到或用户提供的体脂率"),
                "posture_note": string("中性、非诊断的可见体态观察"),
                "safety_note": string("局限性与安全提醒")
            ], required: ["record_id"])
        case .updateGym:
            object([
                "gym_name": string("场馆名称。只有同名才更新已有场馆，否则新建；指已有场馆时照抄上下文中的名称。省略则使用当前健身房"),
                "summary": string("与训练有关的环境总结"),
                "media_source": string(
                    "可选的照片来源声明；明确继续紧邻上一轮图片时选 recent_gym_turn",
                    values: ["current_turn", "recent_gym_turn"]
                ),
                "equipment": array(
                    object([
                        "name": string("器械名称"),
                        "category": string("力量、有氧、自由重量或功能训练"),
                        "capabilities": string("可支持的动作或肌群"),
                        "confidence": number("识别置信度 0 到 1")
                    ], required: ["name", "category", "capabilities"]),
                    description: "画面中可见的器械，合并重复视角"
                )
            ])
        case .switchGym:
            object(["gym_name": string("目标健身房名称")], required: ["gym_name"])
        case .createProgram:
            object([
                "program_name": string("训练课程名称"),
                "overview": string("用户明确提供、可编辑的课程概览"),
                "schedule_hint": string("用户明确提供的安排提示"),
                "source_workout_record_ids": array(
                    integer("当日已有训练的 record_id"),
                    description: "仅在基于当日已有训练总结课程时提供；按原训练顺序，至少一条"
                ),
                "template_exercises": templateExerciseArrayV3()
            ], required: ["program_name", "template_exercises"])
        case .updateProgram:
            object([
                "program_id": integer("训练课程 Int64 ID"),
                "program_name": string("更新后的训练课程名称；省略则保持不变"),
                "schedule_hint": string("用户明确提供的安排提示"),
                "template_exercises": templateExerciseArrayV3()
            ], required: ["program_id", "template_exercises"])
        case .archiveProgram:
            object([
                "program_id": integer("训练课程 Int64 ID")
            ], required: ["program_id"])
        case .deleteProgram:
            object([
                "program_id": integer("训练课程 Int64 ID")
            ], required: ["program_id"])
        case .startProgram:
            object([
                "program_id": integer("训练课程 Int64 ID"),
                "auto_recording_policy": string(
                    "本次明确选择的录像策略；省略则关闭",
                    values: ["disabled", "one_per_exercise", "every_set"]
                )
            ], required: ["program_id"])
        case .recordPerformanceAnalysis:
            object([
                "performance_id": integer("Performance Int64 ID"),
                "input_fingerprint": string("当前复盘任务明确提供的输入指纹"),
                "evidence": string("按动作阶段描述的可见画面证据"),
                "limitations": string("镜头、遮挡、采样或缺失阶段造成的局限"),
                "feedback": string("中性、可执行、非诊断的一般训练建议")
            ], required: [
                "performance_id",
                "input_fingerprint",
                "evidence",
                "limitations",
                "feedback"
            ])
        case .submitFeedback:
            object([:])
        }
    }

    private func exerciseCreateParameters(includesMuscles: Bool) -> JSONSchema {
        object([
            "exercises": array(
                object([
                    "exercise_name": string("简洁、明确的标准动作名称"),
                    "target_kind": string(
                        "repetitions=按次数，duration=按时长",
                        values: WorkoutTargetKind.allCases.map(\.rawValue)
                    ),
                    "laterality": string(
                        "none=双侧同时，alternating=左右交替，both=左右各做，left/right=仅单侧",
                        values: ExerciseLaterality.allCases.map(\.rawValue)
                    )
                ].merging(includesMuscles ? muscleIDFields : [:]) { existing, _ in existing },
                required: ["exercise_name", "target_kind", "laterality"] + (includesMuscles ? muscleIDFields.keys.sorted() : [])),
                description: "一次创建 1 到 20 个动作；完全同名时返回原 exercise_id"
            )
        ], required: ["exercises"])
    }

    private var muscleIDFields: [String: JSONSchema] {
        let muscles = MuscleGroup.allCases
        let legend = muscles.map { "\($0.rawValue)=\($0.displayName)" }.joined(separator: "、")
        let item = string("受力块 ID：\(legend)", values: muscles.map(\.rawValue))
        return [
            "primary_muscle_ids": array(item, description: "主要受力块，至少选一个 ID，不重复"),
            "secondary_muscle_ids": array(item, description: "辅助受力块，可传空数组，不与主要受力块重叠")
        ]
    }

    private func object(
        _ properties: [String: JSONSchema],
        required: [String] = []
    ) -> JSONSchema {
        JSONSchema(
            type: .object,
            properties: properties,
            required: required.isEmpty ? nil : required,
            additionalProperties: false
        )
    }

    private func mealItemArray() -> JSONSchema {
        array(
            object([
                "name": string("食物名称"),
                "portion_description": string("份量说明"),
                "calories": integer("分项千卡，必填，可以是 0，不能省略"),
                "protein": number("分项蛋白质克数"),
                "carbs": number("分项碳水克数"),
                "fat": number("分项脂肪克数"),
                "food_profile_id": integer("命中的常吃标品 Int64 ID；传入后名称、份量与营养由本机按档案缩放，忽略本项营养数值"),
                "amount": number("标品实际用量；省略按 1 份"),
                "unit": string("标品用量单位：g、mL、serving，或份、杯、瓶、盒、袋、包、罐、个、支；省略按份")
            ], required: ["name"]),
            description: "有序食物项；每个菜品必须给 calories，可以是 0。宏量未知可省略。同一条消息里一起吃的食物写在同一餐的多个菜品里"
        )
    }

    private func string(_ description: String, values: [String]? = nil) -> JSONSchema {
        JSONSchema(type: .string, description: description, enum: values)
    }

    private func boolean(_ description: String) -> JSONSchema {
        JSONSchema(type: .boolean, description: description)
    }

    private func integer(_ description: String) -> JSONSchema {
        JSONSchema(
            type: .integer,
            description: "\(description)。请传 JSON integer，不要加引号或单位"
        )
    }

    private func number(_ description: String) -> JSONSchema {
        JSONSchema(
            type: .number,
            description: "\(description)。请传 JSON number，不要加引号或单位；1/3 先换算为 0.333"
        )
    }

    private func array(_ items: JSONSchema, description: String) -> JSONSchema {
        JSONSchema(type: .array, description: description, items: items)
    }

    private func workoutSetEntries(_ description: String) -> JSONSchema {
        array(
            object([
                "logical_set_index": integer("从 1 开始的逻辑组序号；左右两侧使用相同序号。「A×B组」共 B 组"),
                "side": string(
                    "none=双侧同时或不区分，left/right=对应单侧 effort",
                    values: WorkoutEffortSide.allCases.map(\.rawValue)
                ),
                "target_kind": string(
                    "repetitions 只填 reps；duration 只填 duration_seconds",
                    values: WorkoutTargetKind.allCases.map(\.rawValue)
                ),
                "reps": integer("该组明确完成的次数。「A×B组」中每组次数是 A"),
                "duration_seconds": integer("按时长动作该组明确完成的秒数；与 reps 二选一"),
                "external_weight_kg": number("必须填写；自重或无外负荷填 0，禁止省略"),
                "rest_seconds": integer(
                    "该 effort 之后的组间或换侧间歇秒数。必须填写；用户未说明时填 0，0 是零秒休息。用户只给一个组间间歇时写在每个非最后逻辑组；最后一组不要写组后间歇"
                )
            ], required: ["logical_set_index", "side", "target_kind", "external_weight_kg"]),
            description: description
        )
    }

    private func workoutCreateItems() -> JSONSchema {
        array(
            object([
                "exercise_id": integer("必须存在且未归档的动作 Int64 ID"),
                "target_kind": string(
                    "本次记录的明确完成方式",
                    values: WorkoutTargetKind.allCases.map(\.rawValue)
                ),
                "laterality": string(
                    "none=双侧同时；alternating=左右交替；both=左右各做；left/right=仅单侧",
                    values: ExerciseLaterality.allCases.map(\.rawValue)
                ),
                "occurred_at": string("带时区 ISO-8601 发生时间。事情发生在默认记录时间以外的日期或时刻时必填，只知道日期时沿用默认钟点；否则省略"),
                "set_entries": workoutSetEntries(
                    "按实际顺序保存每组事实；外部重量与非最后逻辑组间歇必须填写，未说明时填 0。组数永远取紧挨着「组」字的那个数字，另一个数字是每组次数，乘号写成 ×、x 或 * 都一样。「A×B组」是 B 组、每组 A 次，"
                        + "例如「3×5组」是 5 组各 3 次，「6x2组」是 2 组各 6 次；「A组×B次」是 A 组、每组 B 次，例如「3组×5次」是 3 组各 5 次。写入前核对 set_entries 的组数等于「组」字前的数字。"
                        + "「N×M组 + K」必须写成 M 组 N 次再加 1 组 K 次"
                ),
                "rest_seconds": integer("组间休息秒数；用户未说明时填 0"),
                "duration_minutes": integer("用户明确提供的训练时长分钟数"),
                "calories": integer("用户在文字或图片中明确提供的训练消耗 kcal；未提供时省略，由本机 MET 公式计算，不要自行估算"),
                "calories_scope": string("仅按用户明确证据：active 不含静息，gross 含静息；不清楚省略或 unknown，不猜测", values: ["active", "gross", "unknown"]),
                "form_score": integer("有充分视频证据时的动作评分"),
                "intensity": string("有证据的负荷判断"),
                "feedback": string("有证据的动作反馈")
            ], required: ["exercise_id", "target_kind", "laterality", "set_entries"]),
            description: "一次课的多条训练记录，每条绑定已有动作 ID；同一动作连续的各组即使重量或间歇不同也写在同一条里；不要指定 record_id。最多 20 条。"
        )
    }

    private func templateExerciseArrayV3() -> JSONSchema {
        array(
            object([
                "exercise_id": integer("动作 Int64 ID，必须大于 0"),
                "order": integer("从 1 开始且不重复的动作顺序"),
                "laterality": string(
                    "none=双侧同时；alternating=左右交替；both=左右各做（先左后右）；left/right=仅单侧",
                    values: ExerciseLaterality.allCases.map(\.rawValue)
                ),
                "target_rest_seconds": integer("动作各组之间的统一间歇，0 到 3600 秒"),
                "rest_between_sides_seconds": integer("左右分开动作统一换侧间歇，0 到 3600 秒；仅 both 可用"),
                "equipment_kind": string("用户明确指定的必要器械"),
                "notes": string("用户明确提供的动作备注"),
                "set_prescriptions": array(
                    object([
                        "order": integer("从 1 开始且不重复的逻辑组顺序"),
                        "kind": string(
                            "组类型",
                            values: [WorkoutSetKind.warmup.rawValue, WorkoutSetKind.working.rawValue]
                        ),
                        "target_kind": string(
                            "目标类型；repetitions 只提供 target_reps，duration 只提供 target_duration_seconds",
                            values: WorkoutTargetKind.allCases.map(\.rawValue)
                        ),
                        "target_reps": integer("次数目标，1 到 1000"),
                        "target_duration_seconds": integer("时长目标秒数，1 到 86400"),
                        "target_weight_kg": number("不区分侧别或双侧共用的外部重量，0 到 1000 kg"),
                        "left_weight_kg": number("左侧外部重量，0 到 1000 kg"),
                        "right_weight_kg": number("右侧外部重量，0 到 1000 kg"),
                        "notes": string("本组备注")
                    ], required: ["order", "kind", "target_kind"]),
                    description: "每组互相独立；至少一组"
                )
            ], required: ["exercise_id", "order", "laterality", "set_prescriptions"]),
            description: "按顺序排列的动作；每个动作包含独立逻辑组"
        )
    }
}
