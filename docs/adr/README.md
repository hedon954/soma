# Soma 架构决策

先读压缩起点，再按顺序阅读最近三个营销版本。版本以 `project.yml` 和 [CHANGELOG](../../CHANGELOG.md) 为准。

| 版本 | 文档 | 范围 |
| --- | --- | --- |
| ≤0.0.39 | [压缩起点](0000-origin-through-0.0.11.md) | 仍然有效的架构决策 |
| 0.0.40 | [ADR 0158](0158-async-workflow-lane-and-assessment-subsession.md)、[ADR 0159](0159-meal-skip-timeline-events.md)、[ADR 0160](0160-local-food-profile-and-progress-grid.md)、[ADR 0161](0161-exercise-workout-bidirectional-index.md) | 异步工作流轨道与动作评估子会话；饮食「没吃」时间线持久化事件卡；常吃标品档案与进展页入口归位；动作与训练记录双向索引及全量动作库联想 |
| 0.0.41 | [ADR 0162](0162-food-profile-items-and-agent-write-guards.md)、[ADR 0163](0163-health-body-source-allowlist.md)、[ADR 0164](0164-long-press-save-images.md) | 标品确定性入账、合并删除授权与动作改名守卫；Apple 健康身体记录只采用 Keep 与 Apple 健康来源；应用内图片长按保存 |
| 0.0.42 | [ADR 0165](0165-controlled-gfm-table-rendering.md)、[ADR 0166](0166-composer-attachment-and-suggestion-layers.md)、[ADR 0167](0167-record-write-claim-guard.md)、[ADR 0168](0168-food-profile-draft-session-supersession.md)、[ADR 0169](0169-body-weight-default-kg-and-large-change-confirm.md)、[ADR 0170](0170-meal-known-calorie-subtotal-and-missing-items.md)、[ADR 0171](0171-reuse-unique-existing-exercise.md)、[ADR 0172](0172-delete-unreferenced-exercise.md)、[ADR 0173](0173-meal-card-historical-snapshot.md) | 渲染已经写出的 GFM 表；输入区附件条与联想条同时显示；无成功写入时不展示已经记下；同规格标品确认卡只保留最新一张；体重单位由提示词按斤或 kg 判断且大幅变动先确认；饮食每项大卡必填且热量差不因单项为空或为零而隐藏；唯一已有动作复用原 ID；无引用动作可删除；饮食聊天卡保留当时快照 |
| 0.0.43 | [ADR 0174](0174-expanded-sectioned-coach-context.md)、[ADR 0175](0175-clarification-continuation.md)、[ADR 0176](0176-model-judged-intent.md)、[ADR 0177](0177-model-judged-exercise-identity.md)、[ADR 0178](0178-model-judged-meal-type.md)、[ADR 0179](0179-coach-correction-memory.md)、[ADR 0180](0180-model-triggered-record-cards.md)、[ADR 0181](0181-training-day-index.md)、[ADR 0182](0182-coach-web-search.md) | 教练上下文扩展到近 7 天并分段去重；澄清续接；意图判断归还模型与原子合并；动作身份由模型判断；餐次由模型判断；纠正记忆；模型触发的记录卡；训练日索引与后台生成；联网搜索 |

每次发布，把滑出窗口的原文移入[文档归档](../archive/README.md)，将仍有效的边界合并进压缩起点。
窗口内最早文档的前驱指向起点。同一修订的正向与反向关系写入两份文档的头部，并由 `make check` 验证。
默认只阅读活文档。产品不变量见[工程契约](../../CLAUDE.md)，验证证据见[验收清单](../acceptance.md)。
新增文档使用[模板](template.md)。
