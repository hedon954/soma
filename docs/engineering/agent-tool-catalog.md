# Agent Tool 目录

- 后续修订：[ADR 0182](../adr/0182-coach-web-search.md)（新增 `web_search`）
- 后续修订：[ADR 0181](../adr/0181-training-day-index.md)（新增训练日工具）
- 后续修订：[ADR 0180](../adr/0180-model-triggered-record-cards.md)（新增 show_daily_meals）
- 后续修订：[ADR 0179](../adr/0179-coach-correction-memory.md)（新增记忆工具）
- 后续修订：[ADR 0178](../adr/0178-model-judged-meal-type.md)（meal_type 必填与本地时间输出）
- 后续修订：[ADR 0177](../adr/0177-model-judged-exercise-identity.md)（create_exercise 只认同名）
- 后续修订：[ADR 0176](../adr/0176-model-judged-intent.md)（移除本地意图检查）
- 后续修订：[ADR 0175](../adr/0175-clarification-continuation.md)（澄清续接与 attach_original_media）
- 后续修订：[ADR 0171](../adr/0171-reuse-unique-existing-exercise.md)（`create_exercise` 遇到唯一已有候选时复用原 ID，多候选返回 `ambiguous_exercise`）
- 后续修订：[ADR 0170](../adr/0170-meal-known-calorie-subtotal-and-missing-items.md)（饮食菜品必须带 calories，0 有效）
- 后续修订：[ADR 0169](../adr/0169-body-weight-default-kg-and-large-change-confirm.md)（体重 `weight` 仍为 kg；未写单位由提示词按斤或 kg 判断；大幅变动先确认）
- 后续修订：[ADR 0168](../adr/0168-food-profile-draft-session-supersession.md)（已有同规格标品时 `propose_food_profile` 返回原档案 ID，改走更新）
- 后续修订：[ADR 0162](../adr/0162-food-profile-items-and-agent-write-guards.md)（饮食菜品可引用 `food_profile_id` 由本机缩放；合并意图授权删除；动作改名守卫）
- 后续修订：[ADR 0160](../adr/0160-local-food-profile-and-progress-grid.md)（新增本地常吃标品工具 `search_food_profiles` / `propose_food_profile` / `update_food_profile`）
- 后续修订：[ADR 0153](../archive/0.0.37/adr/0153-agent-daily-energy-read.md)（本机 Agent 只读当日日账）
- 后续修订：[ADR 0141](../archive/0.0.27/adr/0141-coach-training-schedule-draft.md)（增加不落库的 `propose_training_schedule`）
- 后续修订：[ADR 0000](../adr/0000-origin-through-0.0.11.md)（固定提问工具与曝光例外）
- 后续修订：[ADR 0145](../archive/0.0.30/adr/0145-adaptive-energy-system.md)（明确生活/完整性事实与训练热量口径）

本文件维护当前代码实际支持的 Agent Tool、暴露策略和协议边界。它只做导航与审计，不复制
完整 JSON Schema；可执行事实以源码和测试为准。

## 事实来源

- 名称、描述、严格参数 Schema：`Soma/Services/Conversation/AgentToolName.swift`、
  `Soma/Services/Conversation/AgentToolJSONSchema.swift`。
- 分组与 Loop 开始时的暴露：`Soma/Services/Conversation/AgentToolExposurePolicy.swift`。
- 快捷按钮的工具白名单：`Soma/Services/Settings/AgentInputShortcut.swift`。
- 设备执行：`Soma/Services/Conversation/ConversationRecorderTypedTools.swift` 及各领域扩展。
- 公共结果与本地二次校验：`AgentToolResultV2.swift`、`ConversationRecorderToolV2.swift`。
- 本地/远程统一输入：`AgentModelInput.swift`；远程注册表：`Server/src/tool-registry.ts`。
- 回归：`SomaTests/AgentPromptMigrationRefactorTests.swift`、`AgentReliabilityTests.swift`、
  `AgentBatchCreateToolTests.swift`、`Server/test/`。

## 暴露策略

每次请求把当轮允许的集合放进 API `tools` 参数；System
Prompt 不声明 Tool 名称或 Schema。判断发生在 ReAct Loop 开始时，整轮固定。

- 未选快捷按钮时注册当前执行方式可用的全部 Tool，含 `load_skill`、`read_session_media`（本机直连）与 `ask_user_questions`。Skill 目录完整可见。`get_daily_energy`、`read_session_media` 与 `web_search` 仅由 App 直连的模型调用。
- 选中快捷按钮：只暴露该按钮 `toolNames` 与当前协议的交集；按钮绑定 Skill 时首轮直载完整
  Markdown 与专属上下文。ADR 0082 之后曝光边界由按钮持有，Skill 不再声明工具。
- `.workflow` 独立动作评估子会话（ADR 0158）仅暴露只读查询白名单（动作库元数据、`list_workouts(exercise_id:)` 等），不暴露任何写训练、写饮食或写身体记录的工具，从协议层避免与主 `.chat` 轨道并发写入冲突。
- `ask_user_questions` 与 `read_session_media`（本机直连）始终可用；按钮绑定的确定性操作仍须在当前业务工具曝光范围内。
- 分组（`AgentToolGroup`）只是设置页里勾选工具的分类，不是运行时单位。
- 已经预加载的事实足够时不得重复查询。
- 未知 Tool 名称在保存快捷按钮与运行时都被丢弃，解码失败不能执行。
- 每次模型调用都把本轮工具名写进 Trace model span 与诊断日志（ADR 0083）。

## 当前工具

| 组 | Tool | 用途 |
| --- | --- | --- |
| core | `load_skill` | 未预选 Skill 时按 ID 读取当前生效 Markdown |
| core | `read_session_media` | 本机直连只读工具；按当前会话的 `turn_id`（及可选图片序号）重新载入未附带像素的历史原图 |
| core | `ask_user_questions` | 提问后结束本轮；未设置 selection 时点按即发送。带 selection 时单选或多选，每题自填后一次发送 |
| exercises | `search_exercises`、`create_exercise`、`update_exercise`、`archive_exercise`、`merge_exercises` | 动作搜索、创建、修正、归档和合并 |
| workouts | `list_workouts`、`get_workout`、`get_training_summary`、`create_workout`、`update_workout`、`delete_workout` | 训练记录单一职责 CRUD 与确定性周期训练汇总（不读取 Apple 健康数据） |
| meals | `list_meals`、`get_meal`、`create_meal`、`update_meal`、`delete_meal`、`search_food_profiles`、`propose_food_profile`、`update_food_profile` | 饮食记录单一职责 CRUD、本地常吃标品检索、对话流内一键确认推荐卡与已有档案更新（支持复用历史原图改封面） |
| meals | `get_daily_energy` | 无参数，读取调用时「进展」所见的当日日账 |
| body | `list_body_entries`、`get_body_entry`、`create_body_entry`、`update_body`、`delete_body_entry` | 身体与体态记录单一职责 CRUD |
| body | `record_energy_context` | 明确工作、通勤、家务与逐日饮食/训练/携带完整性；未知保持未知，不返回健康推导 |
| plans | `list_programs`、`get_program`、`create_program`、`update_program`、`archive_program`、`delete_program`、`start_program`、`propose_training_schedule` | 课程读取、创建、直接更新当前处方、归档、删除和带练启动；计划草稿支持动作逐组参数、课程和嵌套计划，只校验不落库 |
| gym | `update_gym`、`switch_gym` | 健身房与器械维护、当前场馆切换 |
| review | `record_performance_analysis` | 保存绑定 Performance 的视频复盘 |
| feedback | `submit_feedback` | 仅在当前 Turn 明确授权时提交产品反馈 |
| meals | `merge_meals` | 把 1–10 条饮食一次并入目标记录并删除来源；白名单同时含 `update_meal`、`delete_meal` 时自动附带 |
| memory | `get_memories`、`save_memory`、`delete_memory` | 读取、保存和删除纠正记忆；教练对话中始终暴露，不能绑定到提问选项 |
| meals | `show_daily_meals` | 展示某天的全天饮食卡，结果 `daily_meals_card`；白名单含 `list_meals` 时自动附带 |
| workouts | `list_training_days`、`show_training_day`、`save_training_arrangement` | 查询训练日索引、展示对照卡（`training_day_card`）、维护训练安排与某天的类型；白名单含 `list_workouts` 时附带前两个，含 `create_workout` 时附带第三个 |
| core | `web_search` | 本机直连的联网搜索；未关闭时始终暴露，未授权时返回本机生成的授权询问 |

## 输入契约

- `ask_user_questions` Schema v1 接收 1–3 个问题，每题最多 6 个选项。可选 `selection` 为 `single` 或 `multiple`；设置后 `allows_custom_input` 必须为 true，选项不能绑定 action，点按只改变选中（多选组装回答仅在属于训练计划提问时附加 `关于这份训练计划：` 前缀，非训练计划问答不附加该前缀）。`text` 是用户口吻的完整句子；
  可选 `action` 绑定当前已开放工具及完整 `arguments_json`，`allows_custom_input` 控制自由输入。
  提问不执行绑定操作；用户点击后重新校验并执行，不需要模型续跑。默认不绑定，回答交回模型继续原请求。递归提问、Skill 加载、反馈外发、媒体复盘和 `create_exercise` 不能绑定。
- 业务 `record_id`、`exercise_id`、`program_id`、`schedule_id`、计划动作 ID 均为正 `Int64`；UUID 只留给
  Session、Turn、Job、Trace、Event、媒体、外部来源和旧备份映射。
- 训练记录 Tool 使用 Schema v4，`create_exercise` 使用 v5。`search_exercises` 返回动作 ID、规范名、`target_kind`、`laterality` 与
  `match_kind`（`canonical`、`alias`、`related`、`similar`），以及肌群、别名、要点、`workout_count`、`last_trained_on`。`has_more` 标明结果是否被截断，`catalog_names`
  是命中内置目录但尚未入库的规范名。动作
  不存在时先搜索，确认无语义等价项后一次 `create_exercise(exercises)`。只有完全同名返回原 `exercise_id`，结果带 `created`。每项显式提供名称、目标
  类型、侧别、`primary_muscle_ids` 和 `secondary_muscle_ids`，再一次 `create_workout(workouts)`。两组 ID 来自受力块枚举，主要至少一项，两组内外均不重复。旧工具版本仍支持恢复。新建训练记录不要传 `record_id`。
- 计划的每个动作也必须绑定动作库 `exercise_id`。用户要求把当日原始训练总结为计划时，
  `create_program` 同时传唯一、同日的 `source_workout_record_ids`；设备组装一次完成 Session，原始
  `WorkoutEntry` 仍是事实本体。
- 训练、饮食、身体 create/update 都支持可选 `occurred_at`。它是带时区 ISO-8601 时间；
- 饮食 create/update 不接受总糖；`glycemic_speed` 只接受 `slow|moderate|fast`，并必须与非空
  `glycemic_assessment` 成对出现。该评估描述餐食组成，不代表个体血糖峰值或诊断；修改菜品会
  清除旧评估。`create_meal` 的 `meal_type` 必填，由模型判断；`update_meal` 省略时保持不变。
  省略时使用 Job 从原始用户 Turn 冻结的 `defaultOccurredAt`，重试、排队和跨午夜不会漂移。
  `defaultOccurredAt` 保留发送时刻的钟点，固定落在会话业务日。事情发生在其他日期或时刻时由模型填写，否则省略。
- 饮食 create/update 的菜品可带 `food_profile_id`，以及可选 `amount` 与 `unit`（`g`、`mL`、`serving`
  或份、杯、瓶、盒、袋、包、罐、个、支）。设备取档案规范名，按 `FoodProfileNutritionScaler` 计算营养并
  覆盖该项模型数值；省略用量按 1 份。档案无单份克重时按份返回 `amount_required`，单位不可换算返回
  `unit_not_convertible`，ID 不存在返回 `not_found`。菜品不持久保存标品 ID，餐食保留营养快照。
  `search_food_profiles` 按词匹配名称、规格、别名与条码，中文词支持有序子序列，用量词只用于优先同规格。
  已有同规格档案时，`propose_food_profile` 不生成确认卡，返回 `food_profile_exists` 和原 `food_profile_id`，由 `update_food_profile` 改单份容量或营养。同一会话同一规格只保留最新一张可操作确认卡。同一餐有多款未建档包装标品时，当轮对每一款分别调用 `propose_food_profile`。
- list/get/create/update/delete 彼此独立；get/update/delete 必须传对应领域的精确 Int64 ID。`list_workouts`、`list_meals`、`list_body_entries` 均支持可选 `cursor` 分页（`limit` 默认 10、上限 30）；`list_workouts` 支持 `exercise_id` 与 `muscle_group` 筛选，通过过采样排除日常活动并附带 `exercise_id`/`primary_muscles`/`secondary_muscles`/`session_id`/`program_name`；`list_meals` 支持 `date_from`/`date_to`、`meal_type`、`query` 与 `include_items` 组合检索。
- `create_workout`/`update_workout` 显式提供本次 `target_kind` 与 `laterality`（支持五种做法：`none` 双侧同时、`alternating` 左右交替、`both` 左右各做、`left` 仅左、`right` 仅右）；每条
  `set_entries` 包含 `logical_set_index`、`side`、`target_kind`、对应的 `reps` 或
  `duration_seconds`、可选外部重量和 `rest_seconds`。`both`（左右各做）与 `alternating`（左右交替，落盘 `alternating: true` 且无换侧间歇）均须把同一逻辑组拆成 left/right
  efforts；`.none` 与左右 effort 冲突返回可重试字段错误。本次写入只反映当次记录 evidence，不再静默覆写 `ExerciseDefinition` 默认侧别或目标类型。
- 新模型调用只广告当前 Schema；create 的 v2/v3 和其他 Tool 明确声明的旧版本仅用于恢复已持久
  Job，仍执行闭合字段、类型、范围与关系校验。
- 训练提供可选 `calories_scope: active|gross|unknown`，只根据明确证据保存口径；`metGross` 仅由本地公式写入。
  `record_energy_context` Schema v1 只接收明确生活事实及最多 31 日日期范围的完整性确认；修改/删除通过能量依据的原生审查页。
  “完善生活信息”发送固定教练请求并清除先前快捷限制，不改变自定义快捷按钮的持久白名单；健康依据不进入 Tool 结果或上下文。
- create 每次都新增独立记录，同一轮可多次调用；纠正、补图或改已有记录必须先 list/get 再 update。
- 每个对象 Schema 都设置 `additionalProperties: false`；兼容 Provider 时发送 `strict: true`，
  设备仍执行本地未知字段、类型、ID、关系和授权校验。
- integer/number 的说明明确要求 JSON 数字。设备只按当轮 Schema 把无单位非负十进制字符串或简单
  分数字符串转换为数字；integer 换算后仍须为整数，带单位或含混文本不转换。
- 删除、外发与高影响操作要求当前用户授权，是否授权由模型判断，本机不检查措辞。删除回执带上被删内容；Apple 健康导入的身体记录返回 `read_only_record`。
- `update_exercise` 改名影响全部历史；`search_exercises` 返回 `workout_count`。`update_gym`、`switch_gym` 只按同名匹配。

- 训练、饮食、身体的 create/update 与 `update_gym` 接受可选 `attach_original_media`，仅用于从输入框续接时继承原请求附件。
- `create_workout`、`update_workout` 的结果 `data` 返回落库后的 `exercise_id` 与 `exercise_name`。
- 工具结果中的时间按 Job 时区输出为带偏移的 ISO 8601。
- `list_training_days` 传 `include_sets` 时一次返回最多 8 天的压缩组次。
- `web_search` 只接收 100 字以内的 `query`，每轮最多 3 次。成功返回 `web_search_results`（`title`、`url`、`summary`、`site`、`date`），无结果返回 `web_search_empty`，失败返回不可重试的 `search_*` 错误。
- `save_training_arrangement` 带 `day_type` 时定下 `date_from` 当天（省略为下一次）的类型，同一时段覆盖，只影响对照、不改写索引；取消可只给 `date_from`。`create_workout` 可选顶层 `day_type` 记录教练判断的当天类型，无效值忽略。`show_training_day` 无参数且当天类型未知时返回 `day_type_required`。

## 结果与错误

Tool 结果使用紧凑 envelope：

```text
ok, code, message, data?, record_refs?, page?, error?
```

- `record_refs` 返回业务类型和 Int64 ID，供 UI 与后续 Turn 稳定引用。
- 错误提供稳定的 `code/field/expected/retryable`，并以 `role: tool` 返回模型修正。
- 已知 Tool 的参数校验失败使用 `invalid_tool_arguments`，保留原 `tool_call_id` 并进入检查点；模型在
  既有步数预算内生成新参数。未知 Tool、安全拒绝和 Schema 版本冲突不降级为可重试错误。
- 幂等签名包含解析后的业务 ID 和最终 `occurred_at`；成功写入在重试时不会重复发生。
- 原始参数、UUID 锚点和 Schema 版本只进入开发者 Trace，不进入普通聊天文案。

## 更新规则

- 新增、删除、重命名 Tool 或改变 Schema/输出时，同一提交更新 iOS 注册表、Server
  注册表、统一 Envelope、本文和确定性测试。
- Tool 和 Tool 权限是 App 固定安全边界；用户可编辑 Prompt、Skill 或快捷按钮只能在当前协议内
  收窄，不能动态新增任意工具。
- 旧 Server 不得静默接受新 Envelope 后降级；协议不兼容时提示更新或切换本地执行。
