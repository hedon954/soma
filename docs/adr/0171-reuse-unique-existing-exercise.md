# ADR 0171 · 唯一已有动作在创建时复用原 ID

- 状态：已替代
- 日期：2026-12-25
- 版本：0.0.42
- 维护者：Soma maintainers
- 修订自：[ADR 0161](0161-exercise-workout-bidirectional-index.md)（动作搜索原先只做规范名、目录别名和简单包含）
- 后续替代：[ADR 0177](0177-model-judged-exercise-identity.md)（取消自动复用相近动作）
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：[BUG 0094](../bugs/0094-incline-walk-creates-duplicate-exercise.md)、[Agent Tool 目录](../engineering/agent-tool-catalog.md)

## 背景

[#50](https://github.com/hedon954/soma/issues/50) 里，动作库已有「爬坡走」，教练仍新建了「跑步机爬坡走」。复现表明 `search_exercises` 用「跑步机爬坡走」能找到「爬坡走」，但 `create_exercise` 只按规范名精确键复用，近义名称会再插入一条。

## 决策

1. **搜索与创建共用匹配**：规范名精确、目录别名、查询包含已有规范名、规范名包含查询，以及输入联想的多级匹配，都算候选。
2. **唯一候选复用**：`create_exercise` 遇到恰好一个已有候选时返回原 `exercise_id`，不改原规范名，动作数不增加。
3. **多个候选拒绝新建**：返回 `ambiguous_exercise`，由教练先问清身份差异。不把户外爬坡和跑步机爬坡一律合并。
4. **没有候选才创建**：库中确无匹配时保持原来的创建路径。

## 未选择的方案

- 只改提示词、不在本机拦截近义创建：模型仍可能忽略 related 候选。
- 把所有包含同一词根的动作自动合并：会把不同动作收成一条。

## 结果

同一动作可唯一确定时，训练历史继续记在原动作上。多个合理候选时不静默新建。

## 验证

- `ExerciseReuseTests.testSearchFindsExistingInclineWalkForNearbyQueries`
- `ExerciseReuseTests.testCreateExerciseReusesUniqueExistingInclineWalk`
- `ExerciseReuseTests.testCreateExerciseAsksWhenTwoInclineCandidatesExist`
- `ExerciseReuseTests.testCreateExerciseStillCreatesWhenLibraryHasNoMatch`
