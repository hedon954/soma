# ADR 0161 · 动作与训练记录双向索引及全量动作库联想

- 状态：已采纳
- 日期：2026-12-12
- 版本：0.0.40
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（聊天快捷输入读取最近训练数据的方式与动作库持久字段）
- 后续修订：[ADR 0171](0171-reuse-unique-existing-exercise.md)（唯一已有动作在创建时复用原 ID）、[ADR 0172](0172-delete-unreferenced-exercise.md)（无引用动作可从动作库删除）
- 后续替代：暂无
- 上游依据：[PRD 000](../prd/000-origin-through-0.0.11.md)
- 下游落地：[数据库结构与 ER 图](../engineering/database-schema.md)、[训练领域模型与运行时协议](../engineering/training-domain-model.md)、[BUG 0081](../bugs/0081-coach-exercise-suggestion-misses-latest-record.md)

## 背景

既有教练输入框动作联想在后台快照里按时间倒序截断拉取最近 140 条 `WorkoutEntry`（含 Apple 健康日常活动行），再与动作列表拼接，导致三个系统性问题：

1. **漏匹配与最近记录为空**：更早练过的动作或被日常活动行挤出 140 条窗口的动作拿不到历史数据，点选后草稿只有动作名；且仅用整句连续子串匹配，遗漏了内置别名（如 `RDL`、`平板卧推`）、空格多词与中文省略中间修饰词（如 `上斜卧推` → `上斜哑铃卧推`）。
2. **全表扫描成本高**：若通过翻页扫描 `WorkoutEntry` 为每个动作补齐历史，只要库里存在尚未练过的动作，每次快照刷新都会遍历全库历史训练。
3. **点选草稿过细**：带练记录了逐组实际休息计时抖动（如 58s / 63s / 61s）或未显示的 warmup/working 差异，直接复用历史展示文本会把 4 组同重量同次数拆成 4 段逐组展开。

## 决策

1. **在 `ExerciseDefinition` 建立持久化双向索引 `workoutEntryIDsData`**：
   - 新增可轻量迁移的持久字段 `workoutEntryIDsData: Data = Data()`（编码 `[UUID]`），按训练发生时间 `(date, id)` 升序维护关联的非日常活动 `WorkoutEntry.id` 列表，使 `.last` 始终指向该动作最近一条训练记录。
   - 保持无 SwiftData 反向 `@Relationship` 约定，规避迁移期反向阻断；所有写入、改名/改期、删除、动作合并与撤销合并统一经 `ExerciseWorkoutIndex` 维护。
   - `Data()`（空字节）表示尚未回填；编码后的 `"[]"`（2 字节）表示已建索引且当前无记录。应用启动由 `SomaDataMigration.migrateIfNeeded` 独立于 `schemaVersion` 执行一次幂等回填；备份恢复经 `repairExerciseRelationships` 确定性重建，不向旧备份 DTO 引入破坏性字段。
2. **全量动作库优先匹配，按双向索引 `.last` 直接定位最近记录**：
   - `CoachSuggestionSnapshotLoader` 加载全部未归档 `ExerciseDefinition`（附带 `BundledExerciseCatalog` 同义别名），按各动作 `workoutEntryIDs.last` 一次性批量按 ID 拉取对应 `WorkoutEntry`，不再全表扫描 `WorkoutEntry`。
   - 仅当某动作 `.last` 指向空组数记录或悬空 ID 时，才沿该动作自己的 `workoutEntryIDs` 向前回退到最近一条有重量/次数/时长或总时长的记录（无更丰富记录时才回退到仅含组数的记录）；未建索引的测试夹具按单动作 ID 兜底查询。
3. **输入框多级模糊匹配与紧凑草稿摘要**：
   - 动作与常吃标品共享句尾活跃片段提取；遇到标点/冒号（如点选后修改 `卧推：65kg 8×4组`）或末尾数量/组次参数（如 `卧推 60kg`）立即收起，不遮挡后续编辑。
   - 动作支持精确、前缀、别名精确/前缀、连续子串、多词、中文有序子序列六级排序；常吃标品同样补齐中文有序子序列匹配。
   - 聊天候选列表不设 5 条硬截断，改为在 `InputSuggestionList` 中保持约 5 行可视高度（`scrollAfter: 5`），超出后以 `LazyVStack` 内部上下滚动并按每批 30 条（`pageSize: 30`）增量加载兜底，同时在快照构建阶段预归一索引键与计数表以控制每次按键耗时。
   - 建议行摘要 `ExerciseSuggestionHistory.composerSummary` 忽略逐组计时抖动与未展示的 `kind` 差异，把连续同值组合并成一段；仅在全部组共享一致换侧/组间间歇时附加间歇文案，并支持纯时长（`durationMinutes`）记录。底层 `ExerciseQuickRecordDraft` 与 `runDeterministicWorkoutAttempt` 完整保留原始逐组、侧别、目标类型与间歇事实。

## 未选择的方案

- **在 `ExerciseDefinition` 上增加 SwiftData `@Relationship(inverse: \WorkoutEntry.exerciseDefinition)`**：违背既有无反向关系迁移契约，且访问关系集合会把该动作全部历史 `WorkoutEntry` 物化进内存，无法只取最后一条。
- **每次按键在主线程现查数据库**：违背输入区零主线程查询的性能红线，会在中文输入法高频键入时引起掉帧。

## 结果

### 正向影响

- 快照加载复杂度从 `O(全库历史 WorkoutEntry)` 降为 `O(活跃动作数)`，历史越久越不退化。
- 全量未归档动作库 100% 可匹配，且覆盖内置别名与中文省略词；点选草稿既不会漏历史，也不会因休息秒数差一两秒而逐组展开。

### 成本与限制

- 所有新增的 `WorkoutEntry` 写入/改期/改动作/删除/合并路径必须经由 `ExerciseWorkoutIndex` 同步索引；该边界由 `ExerciseWorkoutIndexTests` 与 `scripts/check-performance-hotpaths.rb` 回归守护。

## 验证

- `make check` 验证数据库结构文档门禁、生命周期双向链与性能热路径门禁。
- `make verify` 运行全量构建与模拟器单元测试，覆盖 `ExerciseWorkoutIndexTests`、`ExerciseInputSuggestionBuilderTests`、`CoachInputSuggestionBuilderTests` 与 `PerformancePressureTests`。

## 参考

- [数据库结构与 ER 图](../engineering/database-schema.md)
- [训练领域模型与运行时协议](../engineering/training-domain-model.md)
- [BUG 0081](../bugs/0081-coach-exercise-suggestion-misses-latest-record.md)
