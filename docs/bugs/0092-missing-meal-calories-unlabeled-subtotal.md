# BUG 0092 · 一项大卡为空或为零时进展页不显示热量差

- 状态：已修复
- 发现日期：2026-12-23
- 影响范围：饮食详情、聊天饮食卡、`create_meal` / `update_meal`、进展日页热量差
- 上游依据：[ADR 0170](../adr/0170-meal-known-calorie-subtotal-and-missing-items.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

一项菜品大卡为空或为 0 时，进展页不显示热量差。用户认为每项大卡应必填，不能为空。对应 [#46](https://github.com/hedon954/soma/issues/46)。

## 根因

菜品热量目前允许留空。进展把缺热量当成当天摄入不完整，于是隐藏热量差。显式 0 本应有效，但空白和零值在界面上也不容易分开。

## 修复

每项大卡必填，0 可以，空值不能保存。本机不把空值默写成 0。一项为 0 或旧记录仍有空热量时，进展页继续用已记录热量显示热量差。

## 回归门禁

- 自动化测试：留空大卡不能保存；填 0 后重读为 0；一项为 0 或仍有空热量时，进展页仍给出热量差。
- 手工验收：清水汤大卡留空时不能保存；改成 0 后保存，进展页显示热量差。

## 验证

`MealNutritionTotalsTests.testCreateMealRejectsItemsWithoutCaloriesAndKeepsExplicitZero` 与 `ProgressEnergyDeficitTests` 通过。模拟器界面复验待完成。
