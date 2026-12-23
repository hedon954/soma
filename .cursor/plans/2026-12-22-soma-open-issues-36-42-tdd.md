# TDD · 开放 Issue 36–46 教练表格、附图联想、记录纠正与反馈发送

- 状态：#36–#42 已实施；#43–#46 纳入同一未发布版本，实施中
- 对应需求：[PRD 087](../../docs/prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 对应决策：[ADR 0165](../../docs/adr/0165-controlled-gfm-table-rendering.md)、[ADR 0166](../../docs/adr/0166-composer-attachment-and-suggestion-layers.md)、[ADR 0167](../../docs/adr/0167-record-write-claim-guard.md)、[ADR 0168](../../docs/adr/0168-food-profile-draft-session-supersession.md)、[ADR 0169](../../docs/adr/0169-body-weight-default-kg-and-large-change-confirm.md)、[ADR 0170](../../docs/adr/0170-meal-known-calorie-subtotal-and-missing-items.md)
- 代码基线：0.0.41（46）之后的本地分支 `cursor/fix-open-issues-37-42-4e7b`

## 1. 代码级根因

| 位置 | 代码事实 | 用户症状 |
| --- | --- | --- |
| `CoachResponseDocument.parse` | 连续非空行 `joined(separator: " ")` 收成一段；块类型没有 `.table` | #36 表头、分隔行、数据行连成带竖线的正文 |
| `CoachCompletedResponseTextBuilder` | 完成态把整份文档收成一条 `NSAttributedString` | 即便解析出表，现有完成态也无法按列排 |
| `coach_system_prompt.md` 第 10 条 | 「不要输出 HTML、表格…」 | 与用户明确要求表格冲突；模型仍可能写出表 |
| `workout_logging.md`、`create_workout` / `set_entries` 说明 | 原先没有「M 组 + 末组 = M+1 组」 | #37 回执把末组写进第 M 组 |
| `WorkoutLogicalGroupRun` 展示 | 连续同值组压缩后 `×N` 只读 | #38 卡片上看得到组数但不能改 |
| `CoachComposerViews.resolvedContextStrip()` | 有附件就返回 `.attachments`，跳过建议 | #39 附图后第二个食物看不到标品联想 |
| `nutrition_analysis.md`、`FoodProfileDraftPayload.from(items:)` | Skill 只要求 `create_meal` 后推荐；同规格草稿用 Set 去重，后一次被丢掉 | #40 纠正营养表后没有可用的最新确认卡 |
| `SettingsView` 嵌入 `FeedbackView` | 发送在附件和多行输入下面；键盘升起不滚动 | #41 设置页反馈发送被挡住 |
| `ConversationTurnLocalRunner` / `RemoteRunner` | 最终回复原样展示 | #42 无写入仍显示「已记下」 |
| `FoodProfileDraftPayload.from(items:)`、确认卡按消息渲染 | 同规格替换只发生在同一条教练消息内 | #43 补充单份容量后又出现一张可提交的新卡 |
| `create_body_entry` / `update_body`、体态 Skill | `weight` 已是 kg，但写入前不核对原文单位 | #44 未写单位被按磅换算 |
| 身体写入范围校验 | 只检查 0 到 500 kg，不比较历史体重 | #45 147.2 kg 先覆盖再提示异常 |
| `MealRecordEditor`、`ProgressEnergyDeficit` | 已知小计和缺项没有在详情、进展里点名 | #46 小计看起来像完整大卡，缺口被隐藏且无法定位 |

本机 `create_workout` 按 `set_entries` 原样落盘。#37 的邮件没有工具入参，回执写「4 组分别是 10、10、10、8」，优先判断为模型少给一组，而不是保存丢组。

## 2. #36 渲染已写出的 GFM 表

1. `CoachResponseBlock` 增加 `.table(headers:rows:)`。解析识别 `|` 表头、分隔行和数据行；两表之间的 `**小标题**` 仍是段落。
2. 流式完成后的 `CoachResponseView` 与重进会话走同一解析。单元格内联 Markdown 复用现有 inline 准备。
3. 含表格的完成态改为同一条消息内的混合布局：文本块继续用现有文本面，表格块用本地表格视图。不含表格的回复保持单一 `NSAttributedString` 和现有缓存。
4. 窄屏长单元格换行，或整表横向滚动。表面和字色走 `AppTheme`。
5. System 第 10 条改为：不要主动堆长表；用户要求或已经写出 GFM 表时按表输出。继续禁止 HTML、代码围栏和自定义组件。
6. 同步 `docs/engineering/soma-ui-design-system.md`、页面契约、`docs/acceptance.md` 的「只解析标题、段落、分隔线、列表」。
7. 单测用 Issue 演示表断言块类型和单元格。模拟器注入演示回复，浅色/深色、退出再进。

## 3. #37 「M 组 + 末组」（已提交）

- 训练 Skill、`create_workout` 说明和 `set_entries` 说明写明：「`N×M组 + K`」是 M+1 组；「共 M 组，末组 K」仍是 M 组；歧义先问；回执与落盘一致。
- `AgentBatchCreateToolTests.testCreateWorkoutPersistsExtraTrailingSetWithoutDroppingAGroup` 确认 6、6、6、4 原样保存。
- 不在本机用正则改写用户原文。真实模型复验单独记。

## 4. #38 可编辑 `×N`

- `WorkoutRecordDraft.setRunCount(_:representativeGroupID:)`：范围 1...100；增多时在该压缩段末尾复制锚点组，减少时删该段末尾多余组，再重排 `logicalSetIndex` 与 `sourceOrder`。
- 可编辑卡和详情用 `WorkoutRunCountEditor` 绑定现有 `WorkoutNumericField`。只读历史卡保持只读 `×N`，并提供「查看详情」。
- 单测：`testSetRunCountChangesCompressedGroupCountWithoutRewritingOtherRuns`。UI 测试：最新卡把 3 改成 4 后详情重读。

## 5. #39 附件条与联想条两层

1. `resolvedContextStrip()` 改为可同时给出附件和当前 `inputSuggestions`。
2. 布局：附件预览在上，`InputSuggestionList` 在下。点选仍走 `applySuggestion`。
3. 无附件、无建议的空态保持现在的单层或空。
4. 暂存计数条位置不变。
5. 模拟器三条路径：无附件、有附件、去掉附件。浅色和深色。实施时改验收清单的「单层展示」。

## 6. #40 纠正后的标品确认卡

- Skill `when_to_use` 与规则补上：跨轮纠正营养表时先 `update_meal`，无同规格档案则用最新数值和原图 `source_turn_id` / `source_image_index` 调用 `propose_food_profile`。
- `FoodProfileDraftPayload.from(items:)` 按规格键用后一次成功草稿替换前一次。
- 单测：`testLaterFoodProfileDraftReplacesEarlierDraftOfSameVariant`。
- `propose_food_profile` 与 `update_meal` 的工具说明补上纠正后仍要推荐确认卡。不新增 Tool。
- 用户确认前不建档。真实模型复验单独记。

## 7. #41 设置页反馈键盘避让

- 新文件 `SettingsFeedbackKeyboard.swift`：反馈编辑器锚点，以及随键盘 frame、焦点和内容变化把锚点滚到键盘上方。
- `DeferredSettingsFeedbackView()` 保持无参构造，焦点变化走 Environment，避免性能热路径门禁把完整反馈编辑器重新挂进设置根视图的选择提交帧。
- UI 测试：附图、聚焦、输入多行后，浅色和深色下发送可点且位于键盘上方。
- 模拟器没有真机九宫格候选栏；真机中文输入法待复验。

## 8. #42 保存声称守卫

- `RecordWriteClaimGuard` 在本地和远程回合结束时核对。无成功写入、用户在报当前记录、回复声称已记下时，改写为「这次还没有写入记录。没有成功保存前，不能当作已经记下。」
- `CoachMessage.replaceFinalAnswerText` 同步 `message.text` 与对应文本 item。
- 单测覆盖无写入、失败观察、成功写入和回顾旧记录。
- 不根据回复文本补写数据库。

## 9. 文档与落地

- 关键故障：BUG 0082–0088。
- 用户可感知修复写入 `CHANGELOG.md` 的 Unreleased；#36、#39 实施后再补。
- 每个独立 bug 一个 Conventional Commit。完成前 `make check`，收口 `make verify`。
- 修复进入 `main` 之后，才用本机 `gh` 关对应 Issue。不打 tag。

## 10. 明确不做

- 不改 `docs/archive/`。
- 不把 Dependabot PR #17 纳入本轮。

## 11. #43 补充单份容量

- 会话内同一 `variantIdentityKey` 只让最新教练消息展示可操作确认卡。
- 待确认时再次 `propose_food_profile`，带上最新 `serving_grams`，营养基准不变。
- 已保存同规格时，推荐工具返回已有 `food_profile_id`，改走 `update_food_profile`。
- 已按新容量写入的餐食不重算。

## 12. #44 体重缺省千克

- 解析用户原文：无单位按 kg；kg/公斤/千克、磅/lb、斤分别换算一次。
- 模型写入值与换算结果不一致时拒绝保存。
- Skill 和 Schema 写明缺省千克，禁止按历史体重改猜单位。

## 13. #45 大幅体重变动先确认

- 对照纠正目标以外最近一条有效体重。
- 相差达到 10 kg 或 15% 时，创建和更新都拒绝写入，并返回对照值、候选值和单位。
- 用户原文明确确认该千克数后才允许写入。正常波动不拦截。

## 14. #46 热量缺项标明已知小计

- 一项热量为 `nil` 时，详情显示已知小计和缺项菜名，不把小计写成完整大卡。
- 保存前提示缺项，允许补 0 或保持未知。
- 进展页缺口位置写出缺热量的餐食和菜品。
- 显式 0 kcal 保持为 0；未知不写成 0。有缺项时仍不显示缺口数字。
- 关键故障补 BUG 0089–0092。
