# BUG 0090 · 体重未写单位时被按磅换算保存

- 状态：已修复，真实模型待复验
- 发现日期：2026-12-23
- 影响范围：体态 Skill、教练 System 提示词、`create_body_entry`、`update_body`
- 上游依据：[ADR 0169](../adr/0169-body-weight-default-kg-and-large-change-confirm.md)、[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户输入「体重 147.2」，教练按 147.2 磅换算成约 66.8 kg 后创建记录。对应 [#44](https://github.com/hedon954/soma/issues/44)。

## 根因

Soma 一直按 kg 记录体重，但提示词没有要求未写单位时按斤或 kg、结合最近体重和对话判断。模型为了贴近历史数字，把输入理解成了磅。

## 修复

在 System 和体态 Skill 写明：未写单位时按斤或 kg 理解，结合语境和用户基本信息判断，禁止理解成磅。写入仍用 kg。本机不另做单位默认解析。

## 回归门禁

- 手工验收：演示空间在最近体重大约 70 kg 时发送「体重 73.2」，应记为 73.2 kg，不能出现磅换算。明确说「160 磅」时按磅换算一次。真实模型复验单独记录。

## 验证

System 与体态 Skill 已写明未写单位时按斤或 kg 判断，禁止理解成磅。真实模型复验待完成。
