# ADR 0181 · 训练日索引与后台生成

- 状态：已采纳
- 日期：2027-01-02
- 版本：0.0.43
- 维护者：Soma maintainers
- 修订自：无
- 后续修订：暂无
- 后续替代：暂无
- 上游依据：[PRD 088](../prd/088-coach-record-integrity-and-review.md)
- 下游落地：[Agent Tool 目录](../engineering/agent-tool-catalog.md)（新增训练日工具）、[数据库结构与 ER 图](../engineering/database-schema.md)（新增 `TrainingDayIndex` 与 `TrainingArrangement`）、[ReAct 协议](../react-agent.md)（训练日索引）

## 背景

用户想找上一次同类、常规强度的训练日，只能在「全部训练」里逐天翻。

## 决策

1. 新增 `TrainingDayIndex`，每个训练日一条，只含非导入的训练。内容为一句摘要、固定的性质（常规 / 减载）和开放标签。模型指定其中一个标签值作为类型，用于筛选和对照。
2. 新增 `TrainingArrangement` 保存跨天安排，来源是生成索引时的提取和教练调用 `save_training_arrangement`。
3. 生成是一次无工具的模型调用，由 `TrainingDayIndexScheduler` 串行调度：监听训练变更，静默 10 分钟后生成，带练完成后立即生成；结果过期则丢弃；失败重试 2 次后保留旧内容。
4. 沿用 [ADR 0158](0158-async-workflow-lane-and-assessment-subsession.md)「后台执行、不阻塞聊天、不写业务记录」的原则，但不复用 `AgentJob`，避免与动作评估排队和进入人工重试屏障。
5. 用户手动改过的字段不被自动更新覆盖，只有确认重新生成才整体覆盖。
6. `TrainingDayComparison` 是三个入口共用的选取规则：取最近一个同类常规日并跳过减载日。
7. 聊天中的对照卡把展示内容存在工具结果里，历史消息保持原样。
8. 今天对照哪一类由 `TrainingDayComparison.resolve` 统一解析，只读本机数据。顺序为：晚于索引生成的定下类型、今日索引、用户定下的、教练记录时判断的、朴素兜底、训练计划排课、模型预先预测、唯一类型；都没有则由用户选择。
9. 定下的类型复用 `TrainingArrangement`（可选 `dayType`），由 `save_training_arrangement` 或对照面板写入，后写覆盖先写。教练的判断随 `create_workout` 的可选 `day_type` 写入同表。定下的类型只决定对照，不直接改写索引，生成索引时作为参考交给模型。

## 自动出网

本决策授权一条新的自动出网路径，默认开启。

- 内容：当天训练记录、已有索引和词表、当天聊天摘录、近期训练日概要、有效安排。不含照片、视频、位置和 Apple 健康数据。
- 触发：个人空间已配置模型，且训练记录变化。功能启用前的历史不自动生成，补建由用户发起。演示空间只预置索引。
- 接收与保留：只走 App 直连模型，由模型供应商按其政策处理。
- 控制：「全部训练」首次展示说明，菜单中可关闭。
- 失败：保留旧索引，不影响记录和聊天。

## 未选择的方案

- 预设固定分化：不适应个人练法。
- 进入会话时调用模型判断类型：增加等待和费用。
- 本机按动作重合加权打分、无预测时退回最近一类：换动作就失效，且常给出无关类型。
- 复用 `AgentJob`：需要绑定会话和消息，开销和耦合都过高。

## 结果

两个新模型走轻量迁移，进入备份和导出。开关存在本机偏好中。

## 验证

`TrainingDayIndexTests`、`TrainingDayChoiceTests`。
