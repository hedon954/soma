# ADR 0177 · 动作身份由模型判断，本机只认同名

- 状态：已采纳
- 日期：2027-01-02
- 版本：0.0.43
- 维护者：Soma maintainers
- 修订自：[BUG 0094](../bugs/0094-incline-walk-creates-duplicate-exercise.md)（改为由模型结合常练动作和候选判断）
- 替代：[ADR 0171](0171-reuse-unique-existing-exercise.md)（取消自动复用相近动作）
- 后续修订：暂无
- 后续替代：暂无
- 上游依据：[PRD 088](../prd/088-coach-record-integrity-and-review.md)
- 下游落地：[Agent Tool 目录](../engineering/agent-tool-catalog.md)（create_exercise 只认同名）

## 背景

ADR 0171 让 `create_exercise` 在只有一个相近候选时强制复用，结果「哑铃钻石俯卧撑」被记成了「俯卧撑」（#65）。名称包含关系判断不了动作是否相同。

## 决策

1. `create_exercise` 和按名解析只在 `canonicalNameKey` 相同时复用已有动作，其余一律新建。结果带 `created`。
2. `ExerciseNameMatcher` 只服务搜索：在精确、别名、包含和联想之外增加字符重合召回，同级候选中练过的优先。每个候选附带主练肌群、别名、要点、训练次数和最近训练日。
3. 上下文新增「常练动作」段，列出近 90 天练得最多的 40 个动作。
4. 提示词要求模型按器械、姿势、握法判断，拿不准时提问并提供「作为新动作」。
5. 训练写入结果返回落库后的动作 ID 和名称；纠正动作时改绑原记录。
6. 目录别名补全说明和示意图的行为保留，不改变动作身份。

## 未选择的方案

- 调整相似度阈值继续自动复用：阈值无法区分简称和变式。

## 结果

避免近义重复依赖模型判断和召回质量。

## 验证

`ExerciseReuseTests`。
