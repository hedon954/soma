# ADR 0163 · Apple 健康身体记录只采用 Keep 与 Apple 健康来源

- 状态：已采纳
- 日期：2026-12-16
- 版本：0.0.41
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（Apple 健康体重与体脂按自然日取各指标最后有效样本，接收所有来源）
- 后续替代：暂无
- 上游依据：[PRD 086](../prd/086-food-profile-logging-and-body-sources.md)
- 下游落地：[工程契约](../../CLAUDE.md)（External imports）

## 背景

Apple 健康体重与体脂按自然日保留一条健康身体记录，当天各指标取最后一个有效样本（ADR 0000 收口的 ADR 0149/0150 规则），任何来源都参与胜出。COROS App 每次同步都会把用户在 COROS 资料里设置的体重写回 Apple 健康；这个值不是测量结果，却常常是当天最晚的样本，于是身体记录每天显示 COROS 来源和过期体重（[#34](https://github.com/hedon954/soma/issues/34)）。用户明确只要 Keep 与 Apple 健康两个来源。

## 决策

1. **来源白名单**：体重与体脂样本只有被 `BodyMassKnownSource.resolve` 识别为 `.keep`（bundle 含 `gotokeep` 或名称为 Keep）或 `.appleHealth`（bundle 为 `com.apple.Health` 或名称为「健康」/Health，即健康 App 手动录入）时才参与当天胜出；`.unknown` 来源（COROS、其他 App、体脂秤 App）不导入，也不会单独创建健康身体日记录。列表来源图标沿用同一判定，识别与过滤不会分叉。
2. **修复既有日记录**：每次同步时找出当天胜出指标来自白名单外来源的健康身体日记录，复用既有按日回查路径重新读取当天样本，改用白名单来源的最后有效值；当天没有白名单来源的指标置空，全部指标为空时删除该健康导入行。回查失败时本批不应用、不推进游标，下次前台重试。
3. **范围边界**：规则只作用于 Apple 健康身体导入。COROS 日常活动（步数、距离、活动能量）的来源选择不变；手动身体记录、聊天写入的身体记录不受影响；Apple 健康原始样本不修改。

## 未选择的方案

- **只排除 COROS、其余来源照常导入**：能修好这次的问题，但用户明确只要 Keep 与 Apple 健康；其他 App 回写资料体重时同样会污染记录。
- **在设置里为每个来源提供开关**：增加低频设置界面，超出当前反馈范围；真有新的测量来源需要接入时再新增 ADR 扩展白名单或提供开关。
- **优先用「最早」而非「最后」样本**：不能区分资料回写与测量，且改变既有全部来源的取值规则。

## 结果

### 正向影响

- 身体记录与身体曲线只反映用户认可的测量来源，来源标识与过滤共用一套判定。
- 修复走既有删除重采样路径，无需新增持久字段或重建个人库。

### 成本与限制

- 用户以后换用其他体脂秤 App 时，这些数据不会导入，需要扩展白名单；可在聊天里手动记录作为过渡。
- 来源识别依赖 bundle 与名称规则，Keep 或健康 App 改名后需要更新同一判定函数。

## 验证

- `BodyMassDailyRecordTests` 覆盖白名单外样本不建记录、不覆盖 Keep 测量、既有白名单外胜出日改用其余样本或被移除。
- `make check` 中 HealthKit 边界门禁保持通过。

## 参考

- [PRD 086](../prd/086-food-profile-logging-and-body-sources.md)
- `Soma/Services/Health/BodyMassDailyRecordStore.swift`、`Soma/Services/Health/BodyMassImportIdentity.swift`
