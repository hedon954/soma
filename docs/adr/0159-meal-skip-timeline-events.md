# ADR 0159 · 饮食「没吃」标记与撤回作为时间线持久化事件卡

- 状态：已采纳
- 日期：2026-12-10
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（餐次完整性与补餐提醒撤回形态）
- 后续修订：[ADR 0173](0173-meal-card-historical-snapshot.md)（饮食聊天卡保留当时快照）
- 上游依据：[PRD 085](../prd/085-coach-history-and-async-assessment.md)
- 下游落地：[数据库结构与 ER 图](../engineering/database-schema.md)

## 背景

此前 `MealBackfillView` 将「没吃」后的撤回目标保存在顶部提醒卡片的局部内存态 `@State private var undo` 中：

1. 所有待补餐次处理完成后，顶部仍残留一条悬浮撤回条遮挡聊天区；
2. 切换 Tab 或重启 App 后，内存态丢失，无法撤回刚误点的「没吃」标记；
3. 状态变更未进入聊天时间线，用户无法回看何时标记或撤回过哪一天哪一餐。

## 决策

1. **一等持久化时间线事件**：在 `CoachMessage` 新增可选字段 `systemEventData: Data?`（旧库默认 `nil`，零迁移兼容），承载受控的 `CoachSystemEvent`（当前包含 `.mealSkip(MealSkipTimelineEvent)`）。系统事件消息不参与 LLM 上下文投影，也不抢占最新可编辑 AI 回复卡片位置。
2. **生效令牌防误撤回**：在 `EnergyContextEntry` 新增可选字段 `skippedMealTokensData: Data?`，记录各餐次当前生效的 `activeSkipToken: UUID`。每次标记「没吃」生成新令牌并在同一 `ModelContext.save()` 事务中写入 `EnergyContextEntry` 与时间线事件卡。
3. **单卡单次幂等撤回**：撤回操作仅当原卡未被消费、对应餐次仍处于 `skipped` 且 `activeSkipToken` 匹配、且该业务日尚未补记该餐的真实 `MealEntry` 时生效；生效后在同一事务中清除 `skipped` 标记、将原卡标记为已撤回，并在会话末尾追加一条「已撤回没吃标记」事件卡。原卡不受「必须是最后一条消息」限制，继续聊天、切 Tab 或重启后仍可安全撤回一次，连点或过期旧卡零副作用。
4. **顶部补餐提醒去浮条**：移除 `MealBackfillView` 的局部内存态 `undo` 与悬浮撤回条；待补餐次清空后提醒自动收起。

## 结果

- 演示与个人数据空间通过各自 `ModelContainer` 严格隔离；不增加网络请求，不改变备份与健康数据隐私边界。
- 顶部补餐提醒与聊天时间线状态解耦，误点「没吃」后即使继续聊天或重启 App 仍可安全撤回一次，旧卡和重复点击零副作用。
- 未采用方案：继续保留顶部悬浮撤回条并持久化到 `UserDefaults`——仍遮挡主对话且无法在时间线追溯历史操作。
