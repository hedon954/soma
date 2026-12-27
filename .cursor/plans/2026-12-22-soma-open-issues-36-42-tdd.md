# TDD · 开放 Issue 36–52 教练表格、附图联想、记录纠正与反馈发送

- 状态：#36–#52 纳入 0.0.42（构建 47）
- 对应需求：[PRD 087](../../docs/prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 对应决策：[ADR 0165](../../docs/adr/0165-controlled-gfm-table-rendering.md)、[ADR 0166](../../docs/adr/0166-composer-attachment-and-suggestion-layers.md)、[ADR 0167](../../docs/adr/0167-record-write-claim-guard.md)、[ADR 0168](../../docs/adr/0168-food-profile-draft-session-supersession.md)、[ADR 0169](../../docs/adr/0169-body-weight-default-kg-and-large-change-confirm.md)、[ADR 0170](../../docs/adr/0170-meal-known-calorie-subtotal-and-missing-items.md)、[ADR 0171](../../docs/adr/0171-reuse-unique-existing-exercise.md)、[ADR 0172](../../docs/adr/0172-delete-unreferenced-exercise.md)、[ADR 0173](../../docs/adr/0173-meal-card-historical-snapshot.md)
- 代码基线：0.0.41（46）之后的本地分支 `cursor/fix-open-issues-37-42-4e7b`

## 12 月 24 日复核与测试顺序

远程 main 为 3f5b7ec，当前分支代码为 c037266。GitHub 最新发布为 0.0.41（46）。下表定位实现，验收仍需按场景执行。

| 开放项 | 分支提交 | 主要复验 |
| --- | --- | --- |
| #36、#39、#41 | 14c2b29、b99c83f、277928a | 双表重进、附图后第二项联想、设置页中文键盘与多行反馈 |
| #37、#38 | 52ad02a、95af5a3 | 末组追加与总组数两种语义，修改压缩段后重读 |
| #40、#43 | 47cbe3d、cdad1f7 | 跨轮改营养与补容量分别覆盖待确认、已入库两种状态 |
| #42 | de91aed | 无工具、失败、部分成功及历史回顾的回执 |
| #44、#45 | f0f8804、ecd41ab | 未标单位按斤或 kg 结合语境判断，创建和更新遇大幅变化先确认，取消时保留原值 |
| #46 | c037266 | 新菜品缺热量阻止保存，明确零值可保存，旧缺项仍按已知值展示热量差 |

### 新增反馈的最小复现

1. **首次记餐漏标品卡。** 用两款虚构包装食品重放同一轮输入，分别预置零、一、两款同规格档案。资料齐全且没有待确认草稿时，期望一条餐食、两个菜品，分别出现两、一、零张推荐卡。核对命中的档案 ID、create_meal、propose_food_profile 结果及最终可操作卡数。补测已有草稿、商品规格不清、无标签散装食物和重试。先查模型收到的档案及 Skill，再查工具调用和卡片投影。nutrition_analysis.md 已有逐项推荐规则，#40 的跨轮纠正和 #43 的补容量测试无法验证首次混合记餐。缺少历史档案状态时保留待复现结论。
2. **精简同名回执。** coach_system_prompt.md 要求解释动作映射，workout_logging.md 第 5 条只要求解释非规范名。建议统一为精确命中时简短确认。对照原名、别名、易混变体和用户主动追问，分别核对最终文本与写入的动作 ID。使用和未使用训练 Skill 的路径都要验证。
3. **体重同步说明。** DailyActivityScope 绑定个人库和前台状态，BodyMassSyncCoordinator 在启用且前台时刷新，观察回调也经过同一条件。HealthActivitySettingsView 的“重新读取”会同时刷新活动与身体记录。验收连接后首次读取、前台变更、后台新增后回前台、手动重读、演示空间与断开连接。来源遵循 ADR 0163。

### 已有改动与暂不立项的邮件

- 0.0.40 已有单次侧别编辑（352b67b）、完成后收起动作候选（81017e5）、标品确认与历史封面复用（3364d19）、确认按钮调整（2aac334）。12 月 3 日的跨场景推荐已有 7daa2be。
- 0.0.41 已有标品检索和入账（1aa84d6、336a7f9、da23116）、单条动作改绑（9fc3345）及回到最新（1cbc1e6，iOS 18 起）。后续附图联想和标品卡缺失仍按各自路径验证。
- 定位引发的餐食联想已有后续澄清。仅评价样式的旧邮件暂缺可确认的界面定位。设置页发送受遮挡归 #41，表格、组数、未写入回执及 12 月 22–23 日反馈直接复用上表。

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
| 体态 Skill、System 提示词 | 系统存 kg，提示词没禁止把无单位体重理解成磅 | #44 未写单位被按磅换算 |
| 身体写入范围校验 | 只检查 0 到 500 kg，不比较历史体重 | #45 147.2 kg 先覆盖再提示异常 |
| `MealRecordEditor`、`ProgressEnergyDeficit` | 菜品热量可空；缺热量时进展隐藏热量差 | #46 一项为空或为 0 时看不到热量差，大卡也不是必填 |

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

## 12. #44 体重单位由提示词判断

- System 和体态 Skill 写明：未写单位时按斤或 kg，结合最近体重、身高和对话判断。
- 禁止把未写单位的数字理解成磅。明确写出的单位换算一次后以 kg 写入。
- 本机不另做单位默认解析。

## 13. #45 大幅体重变动先确认

- 对照纠正目标以外最近一条有效体重。
- 相差达到 10 kg 或 15% 时，创建和更新都拒绝写入，并返回对照值、候选值和单位。
- 用户原文明确确认该千克数后才允许写入。正常波动不拦截。

## 14. #46 每项大卡必填，热量差继续显示

- 饮食每一项的大卡必填，0 可以，空值不能保存，并指出缺的菜名。
- 本机不把空热量默写成 0。
- 一项为 0 或旧记录仍有空热量时，进展页继续用已记录热量显示热量差。
- `create_meal` / `update_meal` 的菜品必须带热量。
- 关键故障补 BUG 0089–0092。

## 15. #47 同餐多款标品逐项推荐

- Skill 和 `create_meal` / `propose_food_profile` 写明：同一餐每一款未建档包装标品都要在当轮分别推荐。
- 推荐完成前不要结束本轮。散装食品不推荐。
- 同一条消息可同时保留多张不同规格确认卡。

## 16. #48 规范名回执从简

- System 与训练 Skill 统一：精确命中规范名时只确认保存；别名或错字才说明对应规范名。
- 有歧义先问。用户主动追问时再解释依据。

## 17. #49 体重同步说明

- Apple 健康设置写明个人空间打开或回到前台会读取体重和体脂，前台变更通知也会刷新，可点「重新读取」。
- 写清只采用 Keep 与 Apple 健康手动录入。权限不足时指向健康 App 的 Soma 访问设置。
- 关键故障补 BUG 0093。

## 18. #50 已有动作不重复建档

- 搜索与创建共用名称匹配。唯一已有候选复用原 ID。
- 多个合理候选返回 `ambiguous_exercise`。没有匹配才创建。

## 19. #51 删除无引用动作

- 动作管理按稳定 ID 检查训练、课程和带练引用。
- 有引用阻止删除；无引用确认后删除。不新增教练永久删除工具。

## 20. #52 饮食历史卡保留当时份量

- 写入时把当时菜品和营养存到该轮消息。
- 历史卡读快照；详情和进展读当前餐。旧消息无快照时标明当前记录。
