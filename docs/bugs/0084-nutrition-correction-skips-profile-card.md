# BUG 0084 · 跨轮纠正营养表后没有标品保存卡

- 状态：已修复，真实模型待复验
- 发现日期：2026-12-21
- 影响范围：饮食 Skill、`update_meal`、`propose_food_profile`、对话流标品草稿
- 上游依据：[ADR 0160](../adr/0160-local-food-profile-and-progress-grid.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户跨轮纠正包装营养表后，教练只更新了饮食记录，没有给出可确认的标品保存卡。对应 [#40](https://github.com/hedon954/soma/issues/40)。

## 根因

饮食 Skill 只要求 `create_meal` 之后推荐建档。纠正路径走 `update_meal`，当轮也可能不加载饮食 Skill。同一规格若推荐两次，界面保留第一张草稿，纠正后的数值出不来。

## 修复

Skill 要求：纠正营养表并更新原餐后，若仍无同规格档案，用最新数值和原图推荐建档。同一规格的后一次草稿替换前一次。用户确认前不建档。

## 回归门禁

- 自动化测试：`FoodProfileTests.testLaterFoodProfileDraftReplacesEarlierDraftOfSameVariant`。
- 手工验收：演示包装食品先记错再文字纠正，应出现一张使用最新数值和原图的确认卡，不重复记餐。

## 验证

草稿替换测试通过。真实模型复验待完成。
