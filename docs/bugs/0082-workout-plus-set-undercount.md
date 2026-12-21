# BUG 0082 · 「N×M组 + 末组」少算一组

- 状态：已修复，真实模型待复验
- 发现日期：2026-12-21
- 影响范围：教练 `create_workout` 组次展开与回执
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

用户说「10×4组 + 8」时，回执写成 4 组：10、10、10、8。按「前四组各 10 次，另加一组 8 次」应为 5 组。

## 根因

本机按 `set_entries` 原样落盘，不会丢掉已经给出的组。训练记录 Skill 和 `create_workout` 说明没有写清「M 组 + 末组」是 M+1 组，模型把末组次数写进了第 M 组。

## 修复

在训练记录 Skill、`create_workout` 工具说明和 `set_entries` 参数说明中写明展开规则：「共 M 组，末组 K」仍是 M 组；两种读法都成立时先问。回执必须与落盘组次一致。

## 回归门禁

- 自动化测试：`AgentBatchCreateToolTests.testCreateWorkoutPersistsExtraTrailingSetWithoutDroppingAGroup` 确认 6、6、6、4 四组原样保存。
- 手工验收：用演示动作发送「6×3组 + 4」和「先做 3 组，每组 6 次，最后加做 1 组 4 次」，对照工具入参、落盘、卡片和回执。
- 仍无法自动化的风险：真实模型是否遵守新说明。

## 验证

本机四组入参落盘测试通过。真实模型复验待完成。
