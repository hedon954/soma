# BUG 0091 · 体重异常变动先覆盖记录再提示

- 状态：已修复
- 发现日期：2026-12-23
- 影响范围：`create_body_entry`、`update_body`
- 后续修订：[ADR 0176](../adr/0176-model-judged-intent.md)（异常体重确认交给模型）
- 上游依据：[ADR 0169](../adr/0169-body-weight-default-kg-and-large-change-confirm.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户把误存的体重改回千克后，教练先把当天记录改成 147.2 kg，再提示与上次 72.9 kg 相差 74.3 kg。对应 [#45](https://github.com/hedon954/soma/issues/45)。

## 根因

身体写入只校验 0 到 500 kg。与历史体重的数量级差异没有在写入前拦截，确认被留到回执之后。

## 修复

候选体重与对照记录相差达到 10 kg 或 15% 时，创建和更新都先拒绝写入，并返回对照值、候选值和单位。用户确认该千克数后才保存。取消或未确认时原记录不变。

## 回归门禁

- 自动化测试：对照 72.9 kg 时写入 147.2 kg 且用户只说「kg」，记录保持原值；用户确认 147.2 kg 后更新同一条记录。
- 手工验收：先看到确认问题，再决定是否保存。

## 验证

`BodyWeightChangeGuardTests` 覆盖大幅变动未确认不写入、确认后只更新原记录。
