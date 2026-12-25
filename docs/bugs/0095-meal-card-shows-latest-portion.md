# BUG 0095 · 修改饮食份量后先前卡片也显示新值

- 状态：已修复
- 发现日期：2026-12-25
- 影响范围：聊天饮食卡、`CoachMessage` 快照
- 上游依据：[ADR 0173](../adr/0173-meal-card-historical-snapshot.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

先记下「早餐一片吐司」，再改成两片后，先前消息里的饮食卡也显示两片，无法回看当时记录。对应 [#52](https://github.com/hedon954/soma/issues/52)。

## 根因

聊天饮食卡按记录 ID 读取同一条 `MealEntry` 的当前值。更正会改这条记录，旧卡跟着变。

## 修复

写入时把当时菜品和营养存到该轮教练消息。历史卡显示快照；最新卡、详情和进展仍显示当前记录。旧消息没有快照时标明当前记录，不推测历史份量。

## 回归门禁

- 自动化测试：`MealCardSnapshotTests` 确认更正后旧快照仍是一片，当前餐是两片，重试不改写原快照。

## 验证

本机针对性单元测试通过。
