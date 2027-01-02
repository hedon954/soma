# Soma 产品需求

先读压缩起点，再按顺序阅读最近三个营销版本。版本以 `project.yml` 和 [CHANGELOG](../../CHANGELOG.md) 为准。

| 版本 | 文档 | 范围 |
| --- | --- | --- |
| ≤0.0.39 | [压缩起点](000-origin-through-0.0.11.md) | 仍然有效的产品要求 |
| 0.0.40 | [PRD 085](085-coach-history-and-async-assessment.md) | 教练历史查询、边界收口、时间线没吃事件卡、独立异步动作评估与常吃标品（配套[技术方案](../../.cursor/plans/2026-12-09-soma-0.0.40-tdd.md)） |
| 0.0.41 | [PRD 086](086-food-profile-logging-and-body-sources.md) | 标品直接入账与合并、动作改名守卫、Apple 健康身体记录只采用 Keep 与 Apple 健康、图片长按保存、会话回到底部（配套[技术方案](../../.cursor/plans/2026-12-16-soma-0.0.41-tdd.md)） |
| 0.0.42 | [PRD 087](087-coach-reply-tables-composer-and-record-corrections.md) | 教练表格按列阅读、附图时仍可联想、训练组数可改、纠正后标品确认卡、设置页反馈发送可见、无写入不称已记下、补单份容量不新建档、体重单位由提示词按斤或 kg 判断并确认大幅变动、饮食每项大卡必填且热量差继续显示、同餐多款标品逐项建档、规范名回执从简、Apple 健康体重同步说明、已有动作不重复建档、无引用动作可删除、饮食历史卡保留当时份量（配套[技术方案](../../.cursor/plans/2026-12-22-soma-open-issues-36-42-tdd.md)） |

**下一版提案** · [0.0.43 里程碑](https://github.com/hedon954/soma/milestone/1) · [PRD 088](088-coach-record-integrity-and-review.md) · [技术方案](../../.codex/plans/2026-12-31-soma-0.0.43.md)。覆盖 #54–#68 与纠正记忆：语义判断交给教练并清理本地关键词规则，澄清后续接原请求，饮食一次合并，扩大上下文，新增纠正记忆、全天饮食卡、训练日索引与对照、联网搜索。产品方向已于 2027-01-02 确认，未实施。

每次发布，把滑出窗口的原文移入[文档归档](../archive/README.md)，将仍有效的边界合并进压缩起点。
窗口内最早文档的前驱指向起点。同一修订的正向与反向关系写入两份文档的头部，并由 `make check` 验证。
默认只阅读活文档。产品不变量见[工程契约](../../CLAUDE.md)，验证证据见[验收清单](../acceptance.md)。
新增文档使用[模板](template.md)。

0.0.37 的回归见 [BUG 0072 · 营养表列归属](../bugs/0072-nutrition-label-obscured-column.md)、[BUG 0073 · 建议可用性](../bugs/0073-stale-coach-next-actions.md)、[BUG 0074 · 重量校正的实际来源](../bugs/0074-stale-workout-weight-correction.md)和 [BUG 0075 · 仅补记缺失餐次](../bugs/0075-already-recorded-meals-in-backfill.md)。

PRD 082 的补餐输入回归见 [BUG 0076 · 键盘焦点循环](../bugs/0076-meal-backfill-keyboard-watchdog.md)，提醒重进回归见 [BUG 0077 · 关闭提醒的生效范围](../bugs/0077-meal-backfill-dismissal-lifetime.md)。
