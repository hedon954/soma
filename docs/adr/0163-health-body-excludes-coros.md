# ADR 0163 · Apple 健康身体记录排除 COROS 来源

- 状态：已采纳
- 日期：2026-12-16
- 版本：0.0.41
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（Apple 健康体重与体脂按自然日取各指标最后有效样本）
- 后续替代：暂无
- 上游依据：[PRD 086](../prd/086-food-profile-logging-and-body-sources.md)
- 下游落地：[工程契约](../../CLAUDE.md)（External imports）

## 背景

Apple 健康体重与体脂按自然日保留一条健康身体记录，当天各指标取最后一个有效样本（ADR 0000 收口的 ADR 0149/0150 规则）。COROS App 每次同步都会把用户在 COROS 资料里设置的体重写回 Apple 健康。这个值不是测量结果，却常常是当天最晚的样本，于是身体记录每天显示 COROS 来源和过期体重（[#34](https://github.com/hedon954/soma/issues/34)）。用户只希望采用 Keep、Apple 健康手动录入等真实测量来源。

## 决策

1. **导入时排除 COROS**：体重与体脂样本按来源判定，`DailyActivitySourcePreference.isCOROS`（bundle 含 `coros`，或名称含 `COROS` / `高驰`）的样本不参与当天胜出，也不会单独创建健康身体日记录。其他来源（Keep、Apple 健康手动录入、各类体脂秤）照常导入。
2. **修复既有日记录**：每次同步时找出当天胜出指标来自 COROS 的健康身体日记录，复用既有按日回查路径重新读取当天样本，改用其余来源的最后有效值；当天没有其他来源的指标置空，全部指标为空时删除该健康导入行。回查失败时本批不应用、不推进游标，下次前台重试。
3. **范围边界**：规则只作用于 Apple 健康身体导入。COROS 日常活动（步数、距离、活动能量）的来源选择不变；手动身体记录、聊天写入的身体记录不受影响；Apple 健康原始样本不修改。

## 未选择的方案

- **只允许 Keep 与 Apple 健康两个来源**：符合当前单个用户的描述，但会静默丢弃其他真实体脂秤的数据，且需要维护来源白名单。
- **在设置里为每个来源提供开关**：增加低频设置界面，超出当前反馈范围。
- **优先用「最早」而非「最后」样本**：不能区分资料回写与测量，且改变既有全部来源的取值规则。

## 结果

### 正向影响

- 身体记录与身体曲线不再被可穿戴设备的资料体重污染，来源标识回到真实测量来源。
- 修复走既有删除重采样路径，无需新增持久字段或重建个人库。

### 成本与限制

- 用户若真的用 COROS 记录体重测量，这些值不再导入；需要时可在聊天里手动记录。
- 来源识别依赖 bundle 与名称规则，COROS 改名后需要更新同一判定函数。

## 验证

- `BodyMassDailyRecordTests` 覆盖 COROS 样本不创建记录、不覆盖已有测量、既有 COROS 胜出日改用其余样本或被移除。
- `make check` 中 HealthKit 边界门禁保持通过。

## 参考

- [PRD 086](../prd/086-food-profile-logging-and-body-sources.md)
- `Soma/Services/Health/BodyMassDailyRecordStore.swift`、`Soma/Services/Health/DailyActivitySourcePreference.swift`
