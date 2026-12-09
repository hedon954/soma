# Soma 产品需求

先读压缩起点，再按顺序阅读最近三个营销版本。版本以 `project.yml` 和 [CHANGELOG](../../CHANGELOG.md) 为准。

| 版本 | 文档 | 范围 |
| --- | --- | --- |
| ≤0.0.36 | [压缩起点](000-origin-through-0.0.11.md) | 仍然有效的产品要求 |
| 0.0.37 | [PRD 082](082-coach-progress-reliability.md) | 教练连续性、进展可信度与记录体验 |
| 0.0.38 | [PRD 083](083-coach-input-and-training-metadata.md) | 教练输入稳定性、训练元数据与进展明细 |
| 0.0.39 | [PRD 084](084-coach-context-and-weekday.md) | 教练上下文连续性、压缩结果与日期星期 |

待评审的 0.0.40 需求见 [PRD 085](085-soma-0.0.40-feedback.md)（配套[技术设计](../../.codex/plans/2026-12-03-soma-0.0.40-tdd.md)）与第一性原理重构提案 [PRD 086](086-soma-0.0.40-first-principles.md)（配套[技术方案](../../.cursor/plans/2026-12-09-soma-0.0.40-first-principles-tdd.md)），均部分修订 PRD 082、084。

每次发布，把滑出窗口的原文移入[文档归档](../archive/README.md)，将仍有效的边界合并进压缩起点。
窗口内最早文档的前驱指向起点。同一修订的正向与反向关系写入两份文档的头部，并由 `make check` 验证。
默认只阅读活文档。产品不变量见[工程契约](../../CLAUDE.md)，验证证据见[验收清单](../acceptance.md)。
新增文档使用[模板](template.md)。

0.0.37 的回归见 [BUG 0072 · 营养表列归属](../bugs/0072-nutrition-label-obscured-column.md)、[BUG 0073 · 建议可用性](../bugs/0073-stale-coach-next-actions.md)、[BUG 0074 · 重量校正的实际来源](../bugs/0074-stale-workout-weight-correction.md)和 [BUG 0075 · 仅补记缺失餐次](../bugs/0075-already-recorded-meals-in-backfill.md)。

PRD 082 的补餐输入回归见 [BUG 0076 · 键盘焦点循环](../bugs/0076-meal-backfill-keyboard-watchdog.md)，提醒重进回归见 [BUG 0077 · 关闭提醒的生效范围](../bugs/0077-meal-backfill-dismissal-lifetime.md)。
