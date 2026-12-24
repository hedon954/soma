# BUG 0093 · 同一餐首次记录多款包装食品时漏掉标品确认卡

- 状态：已修复，真实模型待复验
- 发现日期：2026-12-24
- 影响范围：饮食 Skill、`create_meal`、`propose_food_profile`
- 上游依据：[ADR 0160](../adr/0160-local-food-profile-and-progress-grid.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户在一条消息里记录两款包装食品，餐食已保存，但没有看到标品确认卡。执行摘要显示本轮创建了饮食，未调用 `propose_food_profile`。对应 [#47](https://github.com/hedon954/soma/issues/47)。

## 根因

饮食 Skill 要求未建档包装标品在 `create_meal` 后推荐，但没有写清同一餐有多款时必须逐款各推荐一次，也不能在推荐完成前结束本轮。模型保存餐食后直接回复，确认卡就不会出现。

## 修复

同一餐里每一款资料足够且尚未建档的包装食品，都在当轮分别调用 `propose_food_profile`。已命中档案的菜品按原档案入账。散装食品不混入草稿。同一规格仍只保留一张可操作卡。

## 回归门禁

- 自动化测试：同一条消息里两款不同规格的草稿会同时保留。
- 手工验收：两款虚构包装食品、分别预置零/一/两款同规格档案时，确认卡数量为两、一、零。真实模型复验单独记录。

## 验证

`FoodProfileTests.testSameTurnKeepsSeparateDraftsForDifferentPackagedFoods` 通过。真实模型复验待完成。
