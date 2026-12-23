# BUG 0090 · 体重未写单位时被按磅换算保存

- 状态：修复中
- 发现日期：2026-12-23
- 影响范围：`create_body_entry`、`update_body`、体态 Skill
- 上游依据：[ADR 0169](../adr/0169-body-weight-default-kg-and-large-change-confirm.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户输入「体重 147.2」，教练按 147.2 磅换算成约 66.8 kg 后创建记录。对应 [#44](https://github.com/hedon954/soma/issues/44)。

## 根因

Tool Schema 的 `weight` 已是千克，但模型和本机都没有在写入前核对用户原文。未写单位时，模型按数值接近历史体重，擅自改用磅。

## 修复

未写单位按 kg。写明磅、斤或公斤时本机换算一次。模型写入值与原文不一致时拒绝保存。

## 回归门禁

- 自动化测试：`体重 147.2` 配 `weight: 66.8` 拒绝写入；`体重 147.2` 配 `147.2` 在无大幅变动对照或已确认后可写；明确「160 磅」换算一次。
- 手工验收：演示空间发送「体重 73.2」，记录为 73.2 kg。

## 验证

待实施后补。
