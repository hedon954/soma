# BUG 0083 · 训练记录卡无法直接改组数

- 状态：已修复
- 发现日期：2026-12-21
- 影响范围：聊天训练原位卡、训练详情里的压缩组数
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

训练组数记错后，可编辑卡片右侧已有 `×N`，但这个数字不能改。用户无法把 3 改成 4 来补上少记的一组。对应 [#38](https://github.com/hedon954/soma/issues/38)。

## 根因

连续同值组被压缩成一段后，`×N` 只是只读标签。要改组数只能走「添加一组」或菜单复制，和卡片上已经展示的组数对不上。

## 修复

可编辑卡片和详情里的 `×N` 改为可直接编辑。把 3 改成 4 时，在该压缩段末尾复制一组，其它段的次数、重量和间歇保持不变。只读历史卡仍显示原来的只读 `×N`，并可通过「查看详情」进入可编辑详情。

## 回归门禁

- 自动化测试：`WorkoutRecordEditorProjectionTests.testSetRunCountChangesCompressedGroupCountWithoutRewritingOtherRuns`；`RecordOptimizationUITests.testLatestWorkoutCardCanEditCompressedSetCount` 把演示卡组数从 3 改成 4，并在详情重读。
- 手工验收：最新可编辑训练卡把 `×3` 改成 `×4`，保存后卡片和详情都显示 4 组。

## 验证

压缩组数投影测试和最新训练卡 UI 回归通过。
