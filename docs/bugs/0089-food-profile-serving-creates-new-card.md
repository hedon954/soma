# BUG 0089 · 补充常吃标品单份容量时重新生成建档卡

- 状态：已修复，真实模型待复验
- 发现日期：2026-12-22
- 影响范围：`propose_food_profile`、对话流标品确认卡、`update_food_profile`
- 上游依据：[ADR 0160](../adr/0160-local-food-profile-and-progress-grid.md)、[ADR 0168](../adr/0168-food-profile-draft-session-supersession.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户只补充「每份是 135ml」后，教练再次推荐常吃标品并生成新卡。对应 [#43](https://github.com/hedon954/soma/issues/43)。

## 根因

同规格草稿只在同一条教练消息内替换。跨轮再次 `propose_food_profile` 时，旧消息上的确认卡仍然可提交。已保存档案缺少单份容量时，Skill 也没有要求改走 `update_food_profile`。

## 修复

会话内同规格只保留最新一张可操作确认卡。待确认时用最新单份容量再推荐一次。已保存时返回已有档案 ID，要求更新原档案，不新建第二张卡。营养基准保持每 100 mL，已入账餐食不重算。

## 回归门禁

- 自动化测试：跨消息同规格草稿只让最新消息持有可操作卡；已保存同规格再推荐不生成草稿。
- 手工验收：待确认卡出现后发送「每份是 135ml」，只剩一张单份为 135 mL 的卡。

## 验证

`FoodProfileTests.testLaterSessionMessageOwnsTheOnlyActionableDraftOfSameVariant` 与 `testProposeFoodProfileReturnsExistingIDInsteadOfANewDraft` 通过。真实模型复验待完成。
