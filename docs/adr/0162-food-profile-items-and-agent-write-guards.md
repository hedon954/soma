# ADR 0162 · 标品确定性入账、合并删除授权与动作改名守卫

- 状态：已采纳
- 日期：2026-12-16
- 版本：0.0.41
- 维护者：Soma maintainers
- 修订自：[ADR 0160](0160-local-food-profile-and-progress-grid.md)（标品命中后由模型按比例缩放写入）、[ADR 0000](0000-origin-through-0.0.11.md)（记录删除只认显式删除字样；`update_exercise` 可无条件改名）
- 后续修订：[ADR 0176](0176-model-judged-intent.md)（第 5–6 项删除与改名关键词检查）
- 后续替代：暂无
- 上游依据：[PRD 086](../prd/086-food-profile-logging-and-body-sources.md)
- 下游落地：[Agent Tool 目录](../engineering/agent-tool-catalog.md)

## 背景

ADR 0160 让本地常吃标品成为营养基准，但入账仍由模型读取 `search_food_profiles` 结果后心算缩放，再把数字写进 `create_meal`。[#33](https://github.com/hedon954/soma/issues/33) 的一次真实对话暴露出这条路径的四个断点：

1. `FoodProfileStore.search` 只做整串包含匹配，「牛奶 450mL」「金典牛奶」查不到「金典鲜牛奶」。
2. 缩放公式 `FoodProfileNutritionScaler.scale` 已存在且有测试，但没有任何工具调用它，模型自己算、自己追问份量。
3. 输入框联想点选的标品只把名称写进文本，本轮上下文里没有档案数据；模型跳过 Skill 时就不会去查。
4. 用户说「合并成一条」后，`RecordDeletionPolicy` 只认「删除/删掉」等字样，`delete_meal` 被拒，模型只能追问。

同一轮反馈里，`update_exercise` 把用户对单条记录的纠正执行成动作库改名，所有历史记录随之改名（12 月 13 日反馈）。

## 决策

1. **饮食菜品可直接引用标品**：`create_meal` 与 `update_meal` 的 `items[]` 增加可选 `food_profile_id`、`amount`、`unit`。
   - 带 `food_profile_id` 的菜品由本机解析：名称取档案规范名，份量描述由用量与单份克重/毫升生成，热量与宏量由 `FoodProfileNutritionScaler` 按「实际用量 / 档案基准」计算，覆盖模型给出的同项数值；档案缺失的营养项保持 `nil`。
   - 省略 `amount` 时按 1 份；省略 `unit` 时按份。档案是 g/mL 基准且没有单份克重时，按份无法换算，工具返回 `amount_required` 结构化错误，由模型询问用量。单位不可换算返回 `unit_not_convertible`。
   - 菜品不持久保存标品 ID；记录保留当时的营养快照，档案后续修改不回写历史餐食（与 ADR 0160 一致）。
   - 参数为可选追加字段，Tool `schemaVersion` 不变，旧调用照常有效；Server 注册表同步字段。
2. **标品检索共享输入框匹配规则**：`search_food_profiles` 改用 `FoodProfileSearchMatcher`，按空白与标点分词，纯用量词（`450mL`、`一瓶`、`2袋`）不参与必选匹配；其余每个词须在规范名、规格、别名或条码中以包含或中文有序子序列命中。排序为整串命中优先、子序列跨度短优先、最近更新优先。
3. **本轮提及的标品进入业务快照**：组装本轮执行上下文时，`FoodProfileMentionMatcher` 在用户原文中查找完整出现的标品规范名或别名（至少 2 个字符），把命中档案的 ID、基准与营养写成一行「本轮提及的常吃标品」追加到冻结的业务快照里。只做完整名称命中，不做模糊猜测；最多 5 条。
4. **一条消息一餐**：`create_meal` 工具描述与饮食 Skill 明确：同一条消息里一起提到的食物写进同一条记录的多个菜品，未说用量的标品按 1 份记录，不追问。
5. **合并即授权删除被合并记录**：`RecordDeletionPolicy` 把当前消息里的明确合并意图（「合并」「并成一条」「merge」）视为对被合并记录的删除授权。饮食合并的约定写进工具描述：保留最早的一条并用 `update_meal` 写入全部菜品，再 `delete_meal` 其余记录，不新建第三条。
6. **动作改名守卫**：`update_exercise` 修改 `exercise_name` 时，如果该动作已有训练记录，且当前用户消息没有提到动作库、改名或重命名，工具返回 `rename_requires_library_intent` 结构化错误，提示改用 `update_workout` 的 `exercise_id` 改绑记录（库里没有就先 `create_exercise`）。完成方式与侧别等字段的修正不受影响。

## 未选择的方案

- **只改提示词让模型「先查档案、别追问」**：模型跳过 Skill 时规则失效，营养数值仍由模型心算，无法测试。
- **在 `MealItem` 持久保存标品 ID**：需要 SwiftData 字段与备份格式变更，而当前产品只需要入账时的快照；留到需要「档案变更回写」时再决策。
- **新增 `merge_meals` 专用工具**：现有 `update_meal` + `delete_meal` 已能完成合并，缺的只是授权规则；新增工具扩大 Tool 面。
- **完全禁止 `update_exercise` 改名**：用户确实会主动修正动作库里的错字，守卫只拦截没有动作库意图的改名。

## 结果

### 正向影响

- 标品记账的营养数值由本机公式决定，同一档案同一用量每次结果一致。
- 联想点选的标品即使模型没加载 Skill，也能在本轮上下文里看到档案数据。
- 合并请求一轮完成；动作库不会因为单条纠正被改名。

### 成本与限制

- 提及匹配只认完整名称或别名，用户写简称时仍需模型调用检索工具。
- 合并授权按文本意图判断，与既有删除授权同为启发式；工具仍只删除模型指定的记录。
- 改名守卫同样基于文本意图；新建后同轮即改名的少数情况会被拦截，模型可改用改绑或询问。

## 验证

- `FoodProfileMealItemResolverTests`、`FoodProfileSearchMatcherTests`、`FoodProfileMentionMatcherTests`、`RecordDeletionPolicyTests`、`ExerciseRenamePolicyTests` 与 `ConversationRecorderToolTests` 覆盖缩放、默认份量、错误码、检索、提及、合并授权与改名守卫。
- `make check` 验证 Server 与设备 Tool 注册表同步、Prompt 资源与文档生命周期链接。

## 参考

- [PRD 086](../prd/086-food-profile-logging-and-body-sources.md)、[ADR 0160](0160-local-food-profile-and-progress-grid.md)
- `Soma/Services/Meals/FoodProfileNutritionScaler.swift`、`Soma/Services/Conversation/RecordMergePolicy.swift`
