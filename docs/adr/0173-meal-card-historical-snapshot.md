# ADR 0173 · 饮食聊天卡保留当时快照

- 状态：已采纳
- 日期：2026-12-25
- 版本：0.0.42
- 维护者：Soma maintainers
- 修订自：[ADR 0159](0159-meal-skip-timeline-events.md)（聊天时间线原先只持久化没吃事件，记录卡始终读取当前 `MealEntry`）
- 后续修订：[ADR 0180](0180-model-triggered-record-cards.md)（全天饮食卡沿用快照）
- 后续替代：暂无
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：[BUG 0095](../bugs/0095-meal-card-shows-latest-portion.md)、[数据库结构与 ER 图](../engineering/database-schema.md)

## 背景

[#52](https://github.com/hedon954/soma/issues/52) 里，后续把早餐从一片改成两片后，先前消息上的饮食卡也显示两片。卡片按 `businessID` 读取同一条 `MealEntry` 的最新值。

## 决策

1. **消息保存当时快照**：`CoachMessage.recordCardSnapshotsData` 保存该轮写入时的菜品、份量和营养。旧消息缺字段时保持为空。
2. **历史卡读快照**：非最新可编辑卡若有快照，显示当时值，并标明「当时记录」。最新卡继续显示当前记录，可编辑。
3. **详情和进展仍读当前餐**：更正只改同一条 `MealEntry`，不新增第二餐。
4. **缺少快照不推测**：旧消息没有原值证据时，标明「当前记录」，不编造历史份量。
5. **重试不改写已有快照**：同一轮重复捕获保留第一次成功写入的值。手动改当前卡时更新该消息快照。

## 未选择的方案

- 每次更正都复制一条新餐：进展会重复计入摄入。
- 历史卡继续读最新 `MealEntry`：无法回看当时记录。

## 结果

按时间顺序能看到每次记录和更正。当前有效值仍以饮食详情和进展为准。备份带上快照字段；旧备份缺字段时按空处理。

## 验证

- `MealCardSnapshotTests.testHistoricalSnapshotKeepsOriginalPortionAfterMealUpdate`
- `MealCardSnapshotTests.testRetryDoesNotReplaceOriginalMealSnapshot`
