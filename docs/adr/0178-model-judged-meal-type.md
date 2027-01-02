# ADR 0178 · 餐次由模型判断

- 状态：已采纳
- 日期：2027-01-02
- 版本：0.0.43
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（第 10 条餐次推断）、[BUG 0039](../bugs/0039-meal-occurrence-and-duration-target-truth.md)（餐次改由模型判断）
- 后续修订：暂无
- 后续替代：暂无
- 上游依据：[PRD 088](../prd/088-coach-record-integrity-and-review.md)
- 下游落地：[Agent Tool 目录](../engineering/agent-tool-catalog.md)（meal_type 必填与本地时间输出）

## 背景

BUG 0039 之后餐次由固定时段决定，只有原话里的关键词能覆盖。固定时段不适应个人作息，#59 里下午的点心被记成晚餐。

## 决策

1. 移除按时段推断和关键词识别。`create_meal` 的 `meal_type` 必填，缺失或非法时返回可重试错误。
2. 模型依次参考用户原话、以往相近时段的归类、当天已记餐次、食物本身和钟点。
3. `update_meal` 只在传入 `meal_type` 时修改餐次。
4. Schema 版本保持 v2，Server 注册表保留该字段可选，由设备端强制，避免旧冻结 Job 因版本不兼容中断。
5. `mealTypeConfirmed` 字段保留但不再参与判断。写入正餐时一律清除当天该餐次的「没吃」标记。
6. 补餐目标结构化存入 `AgentJobContextSnapshot`：本轮业务日和默认记录时间落在目标日，目标餐次作为单轮上下文交给模型。清空草稿即丢弃。
7. 面向模型的时间按 Job 时区输出为带偏移的 ISO 8601。

## 未选择的方案

- 按用户历史在本机学习时段：仍是固定规则，无法结合食物和语境。

## 结果

已有记录的餐次不批量改写。

## 验证

`MealOccurrenceTimeTests`。
