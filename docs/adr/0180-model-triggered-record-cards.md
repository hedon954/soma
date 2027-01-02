# ADR 0180 · 由模型触发的本机记录卡

- 状态：已采纳
- 日期：2027-01-02
- 版本：0.0.43
- 维护者：Soma maintainers
- 修订自：[ADR 0173](0173-meal-card-historical-snapshot.md)（全天饮食卡沿用快照）
- 后续修订：暂无
- 后续替代：暂无
- 上游依据：[PRD 088](../prd/088-coach-record-integrity-and-review.md)
- 下游落地：[Agent Tool 目录](../engineering/agent-tool-catalog.md)（新增 show_daily_meals）

## 背景

用户问今天吃了什么时，只能得到一段文字，想修改还要另找入口。

## 决策

1. 模型通过专用只读工具触发卡片。独立工具避免模型自己查数据时误弹卡片。
2. 卡片内容全部由本机读取真实记录生成，模型只决定是否展示和展示哪一天。界面按固定的结果 `code` 渲染固定组件。
3. `show_daily_meals` 返回 `daily_meals_card`，`data` 含日期、有序记录 ID 和合计。每餐快照写入 `CoachMessage.recordCardSnapshotsData`，`MealCardSnapshot` 增加可选的发生时间。
4. 可编辑性沿用 `ChatRecordEditPolicy`。可编辑时读活记录并复用现有内联编辑；历史卡只读快照，记录后来被删也能回看。用户在当前卡里删除某餐时同步移除该快照。
5. 快照和工具结果随现有备份字段保存。已保存的快捷白名单含 `list_meals` 时自动附带该工具。

## 未选择的方案

- 给 `list_meals` 加展示开关：容易误触发。
- 用 `record_refs` 返回：会被拆成多张单卡。

## 结果

没有新增持久字段。

## 验证

`MealCardSnapshotTests`。
