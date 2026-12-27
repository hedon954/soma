# ADR 0172 · 无引用动作可从动作库删除

- 状态：已采纳
- 日期：2026-12-25
- 版本：0.0.42
- 维护者：Soma maintainers
- 修订自：[ADR 0161](0161-exercise-workout-bidirectional-index.md)（动作库原先只归档或合并，不删除定义）
- 后续替代：暂无
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：[BUG 0096](../bugs/0096-cannot-delete-unused-exercise.md)

## 背景

[#51](https://github.com/hedon954/soma/issues/51) 要求彻底删除多余动作。当前教练和动作管理只做归档，定义和关联仍保留。归档与合并的语义要继续保留。

## 决策

1. **入口在动作管理**：详情进入管理页后可删除，确认框写出动作名。不新增教练永久删除工具。
2. **按稳定 ID 检查当前数据空间**：训练记录、课程动作和带练记录任一存在即阻止删除，并说明类型和数量。用户仍可归档。
3. **提交前再查一次**：确认期间若新增引用，删除失败并保留原动作。取消或保存失败也不删。
4. **无引用才删除定义**：删除后动作库、搜索和联想不再出现该 ID。同名不同 ID 与另一数据空间不受影响。

## 未选择的方案

- 让教练直接永久删除：Issue 要求先明确工具授权，本版只做界面删除。
- 有引用时连带删除训练或课程：会破坏可审查记录。

## 结果

多余且未被引用的动作可以去掉。有历史或课程的动作继续只能归档或合并。

## 验证

- `ExerciseLibraryDeletionTests.testDeleteUnusedExerciseRemovesDefinition`
- `ExerciseLibraryDeletionTests.testDeleteExerciseBlockedWhenWorkoutOrProgramReferencesExist`
