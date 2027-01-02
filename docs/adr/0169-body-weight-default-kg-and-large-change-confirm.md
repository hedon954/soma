# ADR 0169 · 体重单位由提示词按斤或 kg 判断，大幅变动先确认再写入

- 状态：已采纳
- 日期：2026-12-23
- 版本：0.0.42
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（身体记录由固定 Tool 写入；缺失保持未知）
- 后续修订：[ADR 0176](0176-model-judged-intent.md)（第 4–6 项体重阈值）
- 后续替代：暂无
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：[BUG 0090](../bugs/0090-weight-without-unit-assumed-pounds.md)、[BUG 0091](../bugs/0091-weight-overwrite-before-anomaly-confirm.md)、[Agent Tool 目录](../engineering/agent-tool-catalog.md)

## 背景

[#44](https://github.com/hedon954/soma/issues/44) 里，用户只输入「体重 147.2」，教练按磅换算成约 66.8 kg 后写入。Soma 的体重记录、界面和 Tool Schema 一直使用 kg。模型把未写单位的数字理解成磅，和系统口径矛盾。

维护者确认：不要在本机再做一套单位默认。缺省斤或 kg 写进提示词，再根据语境和用户基本信息判断。[#45](https://github.com/hedon954/soma/issues/45) 里，用户随后只回复「kg」，教练先把当天记录改成 147.2 kg，再提示与上次 72.9 kg 相差 74.3 kg。大幅变动仍须在写入前确认。

## 决策

1. **存储单位仍是千克**：`create_body_entry` / `update_body` 的 `weight` 继续只收 kg。
2. **提示词负责理解单位**：System 和体态 Skill 写明：未写单位时按斤或 kg 理解，结合最近体重、身高和对话用语判断；禁止理解成磅。用户明确写出磅、斤或公斤时按该单位换算一次再写入 kg。
3. **本机不解析默认单位**：不在写入路径用正则把无单位数字强制当成某一种单位。
4. **对照最近有效体重**：比较基准是纠正目标以外、最近一条有效体重。没有对照记录时，不做大幅变动确认。
5. **大幅变动先确认**：候选值与对照相差达到 10 kg 或 15% 时，`create_body_entry` 和 `update_body` 拒绝写入，并返回对照值、候选值和单位。用户取消或未确认时原记录不变。用户明确确认该千克数后允许保存真实的大幅变化。
6. **正常波动直接写**：未达到上述阈值的变化不额外确认。
7. **更新不新增**：确认后的更新只改目标记录，不另建一条。

## 未选择的方案

- 本机把未写单位的数字一律当成 kg：维护者要求由提示词结合语境判断斤或 kg。
- 只改提示词、大幅变动仍先写后问：#45 已经证明模型会先覆盖再解释。
- 把所有体重写入都改成确认卡：正常记录会被多余打断。

## 结果

### 正向影响

- 模型不再把 Soma 里的体重理解成磅。
- 未写单位时按斤或 kg、结合最近记录判断，再以 kg 落盘。
- 从 72.9 kg 改到 147.2 kg 时，写入前就能看到对照并确认。

### 成本与限制

- 单位理解依赖提示词和真实模型复验。
- 10 kg / 15% 是防误写门槛，不是健康标准。

## 验证

- 提示词和体态 Skill 写明未写单位时按斤或 kg 判断，禁止按磅理解。
- 大幅变动未确认时不创建、不覆盖；确认后写入一次。
- 70.2 kg 到 70.5 kg 这类正常波动不拦截。

## 参考

- [PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- [Agent Tool 目录](../engineering/agent-tool-catalog.md)
