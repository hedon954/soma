# BUG 0081 · 教练动作联想漏匹配、点选草稿过细或为空

- 状态：已复现并修复，真机待复验
- 上游依据：[ADR 0161](../adr/0161-exercise-workout-bidirectional-index.md)、[训练领域模型 · 聊天快捷输入](../engineering/training-domain-model.md)

## 症状

1. 动作库里明确存在的动作在教练输入框里经常匹配不到（例如省略中间器械词 `上斜卧推` 匹配不到 `上斜哑铃卧推`、输入常见别名如 `RDL` / `平板卧推` 匹配不到、或在训练/进展 Tab 新增动作后切回教练页看不到）。
2. 点选动作建议后，填入输入框的草稿要么为空（只有动作名没有上次组数重量），要么因为每组实际休息差几秒把相同组数拆成逐组明细。

## 根因

1. **没有双向索引，用全局前 140 条 `WorkoutEntry` 截断拼接**：`CoachSuggestionSnapshotLoader` 之前只拉全库最近 140 条 `WorkoutEntry`（还包含 Apple 健康日常活动行），大量较早训练的动作直接丢失最近记录；且未投影的空带练会话生成 `"尚无完成数据"` 会覆盖更早的真实记录。
2. **动作匹配规则过窄且快照刷新漏掉跨 Tab / 跨 Context 保存**：之前仅做 `canonicalName.localizedCaseInsensitiveContains(整段草稿)`，不支持内置别名、多词空格、中文有序子序列与句首上下文前缀；`CoachView` 切回前台时 `onAppear` 未补拉已脏的建议快照，且仅监听单一 `modelContext` 对象。
3. **摘要直接套用历史明细格式**：`WorkoutHistoryFormatter.text` 会因每组实际休息秒数抖动（58s / 63s / 61s）或未显示的 `warmup`/`working` 差异拆分连续同值组，且未处理纯时长（`durationMinutes`）记录；快捷提交 `runDeterministicWorkoutAttempt` 还丢失了侧别、目标类型与时长字段。

## 修复

1. **建立双向索引**：在 `ExerciseDefinition` 新增 `workoutEntryIDsData`（按 `(date, id)` 升序存 `[UUID]`），统一由 `ExerciseWorkoutIndex` 在创建、更新、改期、改动作、删除、合并、撤销合并及启动迁移/备份恢复时维护；`CoachSuggestionSnapshotLoader` 改为读取全量未归档动作库并按 `workoutEntryIDs.last` 批量按 ID 直取最近训练记录，彻底消除全表扫描。
2. **多级模糊匹配与精准收起**：`ExerciseInputSuggestionBuilder` 与 `CoachInputSuggestionBuilder` 补齐精确、前缀、内置别名、连续子串、空格多词与中文有序子序列六级匹配；动作同样采用句尾活跃片段提取与局部替换，在输入冒号参数（如编辑 `卧推：65kg 8×4组`）或末尾数量词（如 `卧推 60kg`）时自动收起。
3. **紧凑草稿与完整快捷提交**：`ExerciseSuggestionHistory.composerSummary` 忽略逐组休息抖动与未展示 `kind`，仅在全部组一致时保留 `换侧Xs` / `间歇Ys`，支持 `durationMinutes`，并跳过空记录回退到更早有效记录；`CoachView` 修复跨 Tab 与同容器刷新；`runDeterministicWorkoutAttempt` 保留完整逐组侧别与时长证据。

## 回归门禁

- `ExerciseWorkoutIndexTests` 覆盖新增、补记早于最新日期、改期、换动作、删除、合并/撤销合并、排除日常活动与幂等启动回填。
- `ExerciseInputSuggestionBuilderTests` 与 `CoachInputSuggestionBuilderTests` 覆盖全量多级模糊匹配（别名、多词、中文有序子序列、句尾前缀）、编辑重量/组数时自动收起、句尾局部替换、紧凑摘要合并抖动间歇与纯时长记录。
- `PerformancePressureTests` 覆盖双向索引直接按 `.last` 读取跨数百条记录的历史并跳过空记录，且 `scripts/check-performance-hotpaths.rb` 禁止恢复全表分页扫描。
