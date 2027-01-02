# BUG 0094 · 记录爬坡走时忽略已有动作并重复建档

- 状态：已修复，真实模型待复验
- 发现日期：2026-12-25
- 影响范围：`search_exercises`、`create_exercise`
- 后续修订：[ADR 0177](../adr/0177-model-judged-exercise-identity.md)（改为由模型结合常练动作和候选判断）
- 上游依据：[ADR 0171](../adr/0171-reuse-unique-existing-exercise.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

动作库已有「爬坡走」，教练称库里没有该动作，并新增「跑步机爬坡走」。对应 [#50](https://github.com/hedon954/soma/issues/50)。

## 根因

搜索用近义名称可以找到已有「爬坡走」，但创建只按规范名精确键复用。「跑步机爬坡走」与「爬坡走」键不同，会再插入一条。

## 修复

搜索与创建共用匹配。唯一已有候选时返回原 ID。多个合理候选时拒绝新建。没有匹配时仍可创建。

## 回归门禁

- 自动化测试：`ExerciseReuseTests` 覆盖近义搜索、唯一复用、双候选拒绝和正常创建。
- 仍无法自动化的风险：真实模型是否先搜索再复用。

## 验证

本机针对性单元测试通过。真实模型复验待完成。
