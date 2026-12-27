# ADR 0168 · 同规格标品确认卡在会话内只保留最新一张

- 状态：已采纳
- 日期：2026-12-23
- 版本：0.0.42
- 维护者：Soma maintainers
- 修订自：[ADR 0160](0160-local-food-profile-and-progress-grid.md)（未建档包装标品须经确认卡；同规格后一次草稿原先只在同一条消息内替换）
- 后续替代：暂无
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：[BUG 0089](../bugs/0089-food-profile-serving-creates-new-card.md)、[Agent Tool 目录](../engineering/agent-tool-catalog.md)

## 背景

[#43](https://github.com/hedon954/soma/issues/43) 里，用户先得到一张待确认的常吃标品卡，随后只补充「每份是 135ml」。教练再次调用 `propose_food_profile`，对话里出现新卡。同一条消息内的后一次草稿已经会替换前一次，但跨轮草稿挂在各自的教练消息上，旧卡仍可提交。

若档案已经入库，补充单份容量应改原档案，不能再发建档卡。

## 决策

1. **会话内同规格只留最新卡**：后一条教练消息再次推荐同一 `variantIdentityKey` 时，更早消息上的同规格确认卡不再可操作。
2. **待确认时更新草稿**：用户补充单份容量或纠正营养时，继续 `propose_food_profile`，用最新 `serving_grams` 和营养值生成草稿；营养基准保持原 `reference_amount` / `reference_unit`。
3. **已保存时改原档案**：库中已有同规格档案时，`propose_food_profile` 不生成新卡，并返回已有 `food_profile_id`，要求改走 `update_food_profile`。
4. **不重算已入账餐食**：已按新单份容量写入的餐食快照保持不变，不因补档案容量再次缩放。

## 未选择的方案

- 静默改写更早消息里的草稿 JSON：会改历史回合事实，也不利于审查。
- 用户补充容量时直接 `update_food_profile` 建档：违反确认后才入库。
- 用规格字符串区分 135 mL 单份：单份容量不是规格身份，会拆出第二份档案。

## 结果

### 正向影响

- 待确认路径上只有一张可点的确认卡，旧值不能再提交。
- 已保存路径保持档案 ID，只更新单份容量。

### 成本与限制

- 可见窗口之外的更早消息若仍渲染，也按同一所有权隐藏旧卡。
- 真实模型仍可能漏调更新工具；本机拒绝重复建档卡，但不代替模型去改已保存档案。

## 验证

- 同规格后一次草稿替换前一次；跨消息只让最新消息持有可操作卡。
- 已保存同规格再推荐时不生成草稿，并给出已有档案 ID。

## 参考

- [PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- [ADR 0160](0160-local-food-profile-and-progress-grid.md)
- [ADR 0162](0162-food-profile-items-and-agent-write-guards.md)
