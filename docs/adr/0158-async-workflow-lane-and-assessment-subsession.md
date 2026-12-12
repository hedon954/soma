# ADR 0158 · 异步工作流执行轨道与动作评估独立子会话

- 状态：已采纳
- 日期：2026-12-10
- 版本：0.0.40
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（Agent Job 执行队列隔离、专用子会话边界与双端事件投影）
- 后续替代：暂无
- 上游依据：[PRD 085](../prd/085-coach-history-and-async-assessment.md)
- 下游落地：[数据库结构与 ER 图](../engineering/database-schema.md)

## 背景

Soma 的日常教练主流程采用单数据空间全局 FIFO 的 `AgentJob` 队列与按日组织的 `ConversationSession`，适合高频率、短往返的饮食/训练记录与问答。但在实施动作评估（[#26](https://github.com/hedon954/soma/issues/26)）等高密度多步骤任务时，原有单一队列与单一主聊天流暴露出三类结构性冲突：

1. **长耗时视频分析阻塞主会话**：完整训练视频上传与多模态推理耗时显著高于普通图文记餐。若与日常对话共享同一条全局 FIFO 队列，用户在评估分析期间无法继续记餐、记练或提问。
2. **高密度多轮过程撑爆主聊天与上下文**：真实的动作评估包含 Skills 计划初始化、拍前机位问答、历史基准对照、视频按时间点拆解、垫片或调姿后补拍第二组视频对比与持续追问。全部摊平在日常 Session 中会冲散时间线、放大无关上下文，且事后难以按动作归档对比。
3. **重造静态表单或第二套聊天引擎得不偿失**：动作评估并非一次性填表，用户在拍前与拍后都需要自然语言与多媒体交互；但若为评估另写一套独立的流式消息存储、视频上传、重试与 Markdown 渲染管线，又会引入大量重复状态与维护风险。

因此需要一项长期架构决策：在不破坏主聊天顺序一致性和数据真值边界的前提下，为高密度异步工作流建立通用的**执行轨道隔离 + 复用 `ConversationSession` 的独立子会话 + 单源事件双端投影**底座。

## 决策

### 1. 执行轨道隔离（`AgentJob` Lane Isolation）

- 在 `AgentJob` 新增向后兼容的执行轨道字段 `laneRaw: String = AgentJobLane.chat.rawValue`（枚举 `.chat` / `.workflow`；旧库记录默认 `.chat`）。
- 调度器与 `AgentJobStore` 按轨道隔离领取与恢复：
  - **`.chat` 轨道**：严格保持既有单数据空间 FIFO 串行，确保主聊天消息顺序、上下文前缀与业务写入因果关系不变。
  - **`.workflow` 轨道**：允许与 `.chat` 并发运行（同一 `dataSpace` 内默认限 1 个活跃 `.workflow` 任务，避免争抢网络带宽与本地算力），**完全复用既有 `AgentExecutionBackend`（本地/远程执行、step 检查点、租约过期恢复、前台续跑、显式取消与单步重试）**。
- 任一轨道发生 `staged` / `waitingForUser` / 失败时，仅影响自身轨道，**绝不连带暂存或阻塞另一轨道**。

### 2. 复用 `ConversationSession` 的独立评估子会话

- 在 `ConversationSession` 新增向后兼容的会话类型字段 `kindRaw: String = ConversationSessionKind.coach.rawValue`（枚举 `.coach` / `.workflow`；旧库记录默认 `.coach`）。
- 每次动作评估创建一个专属 `.workflow` 子 `ConversationSession`，直接复用既有 `CoachMessage`、`AgentJob`、`PersistentAgentEvent`、流式文本缓冲、视频上传与降级（`AgentModelVideoFallback`）、受控 Markdown 渲染与离线动作预览卡（`#28`），**不另造第二套对话引擎**。
- **可见性与入口隔离**：
  - `ConversationSessionController.resolveForEntry`、`returnToToday` 以及教练页左上角的日常历史会话列表**严格仅查询 `.coach` 会话**；评估子会话绝不混入日常历史抽屉。
  - 用户通过两个语义入口进入该子会话：① 发起该次评估的主 Session 概览卡片；② 对应动作详情页的「历史动作评估」列表。
- **上下文天然聚焦**：评估子会话只装配当前动作的目标元数据、评估 Skills 协议、该动作近期可比历史基准与本子会话内的消息/视频，不注入无关的当日杂聊；主聊天 `.coach` 会话也只感知概览卡的精简摘要，不引入子会话的冗长细节。

### 3. 轻量评估聚合模型与可折叠计划头

- 新增 `@Model final class MovementAssessment`（归属 `SomaDataSchema`，按 `dataSpace` 隔离）：
  - 核心字段：`id: UUID`、`dataSpaceRaw: String`、`exerciseID: UUID?`、`exerciseName: String`、`childSessionID: UUID`、`originSessionID: UUID?`、`originMessageID: UUID?`、`statusRaw: String`（`planning` / `waitingForVideo` / `analyzing` / `completed` / `failed`）、`planStepsData: Data`（由一个或多个可组合 Skills 初始化的有序步骤数组，含每步 ID、标题、状态与简明输出）、`latestSummaryText: String`、`createdAt: Date`、`updatedAt: Date`。
- **界面结构（顶部可折叠计划头 + 下方独立子会话）**：
  - 评估页顶部常驻可折叠「评估计划卡」：展开时清晰展示全部步骤进度与当前等待动作；用户开始多轮追问或完成评估后可一键折叠为单行进度条（如 `5/5 评估步骤已完成 · 展开计划`），把可视区域让给下方子会话。
  - 下方即为独立子会话：段 1（初始化计划 + 离线要点/拍摄角度 + 近期基准）秒级自动完成后停在 `waitingForVideo` 等待态（释放活跃租约），用户既可直接点 `+` 发送视频，也可先在页内提问机位与热身；发送第一组视频后转入 `.workflow` 后台异步分析，用户可立刻返回主聊天；完成后仍可在页内持续追问或补拍第二组视频进行前后对比，最新结论自动同步更新 `latestSummaryText`。

### 4. 单源持久事件 → 双端原位投影

- 评估 Agent 推进计划步骤、产出结论、复评对比或进入等待/失败态时，统一写入 `PersistentAgentEvent`（复用既有 `eventKey` 幂等键与递增序号）：
  - **独立评估页投影**：订阅 `MovementAssessment` 与子 `ConversationSession` 的消息及事件流，实时刷新计划步骤状态与子会话流式气泡。
  - **主 Session 概览卡投影**：发起评估时在主 `.coach` 会话时间线锚定单张持久化概览卡片（绑定 `assessmentID`）；后台事件到来时，**仅按需原位刷新该卡片的状态胶囊、进度条与摘要文案**（初始化 / 待选发视频 / 异步分析中 / 已完成 / 分析中断可重试），**绝不向主聊天重复追加新气泡，也不打断用户当前滚动位置或输入焦点**。

### 5. 只读并发安全与隐私边界

- **严格只读主业务库**：`.workflow` 动作评估 Agent 的工具曝光白名单仅包含只读查询（动作库元数据、`list_workouts(exercise_id:)`）与本次评估自身的计划/摘要更新工具，**不曝光任何写训练、写饮食、写身体记录的 Tool**，从协议层根除与主聊天 `.chat` 轨道并发时的写入冲突。
- **隐私与媒体边界**：
  - 不读取也不外发 Apple 健康原始数据。
  - 本地选择的训练视频仅在用户明确点击发送分析后才发往当前配置的模型；失败或模型不支持完整视频时保留本地原片与已完成步骤，支持直接重试。
  - 严格隔离个人与演示数据空间；实施时同步更新 `docs/engineering/database-schema.md`、本地备份/导出兼容与演示空间清理逻辑。删除某次评估记录时级联清理其专属 `.workflow` 子会话及孤立媒体，并在主 Session 概览卡上安全呈现「已删除评估」或随会话规则清理。

## 未选择的方案

- **把 5 步评估直接塞进主聊天流**：复用成本最低，但会严重污染日常时间线与上下文，且受限于全局 FIFO 队列，视频分析期间会彻底阻塞用户日常记餐记练。
- **做成纯静态多步表单详情页（不支持页内对话）**：虽能隔离主聊天，但无法自然承接「拍前问机位」「追问受限关节替代表达」「垫片后补拍第二组视频对比」等真实私教交互。
- **为动作评估另写一套独立的 `followUpMessagesData` 与聊天渲染引擎**：会复制 `CoachMessage`、流式缓冲、视频上传降级、受控 Markdown 和重试状态机，长期维护成本高且体验容易与主聊天割裂。
- **放开 `.chat` 轨道自身并发**：会破坏日常对话前后轮因果顺序（例如连续两句修正同一顿饭），并引入多轮 Prefix Cache 抖动与并发写冲突。

## 结果

### 正向影响

- **用户顺畅度跃升**：耗时视频评估彻底异步化，不阻塞、不刷屏主聊天；评估页内既有清晰可追踪的步骤计划，又能像独立私教小房间一样自由追问和补拍复评对比。
- **架构高复用与可扩展**：零重复建设第二套聊天引擎；`lane` 隔离 + `.workflow` 子会话 + 主 Session 原位概览卡的模式，天然成为 Soma 未来承载周期深度复盘、多图体态评估等复杂异步子 Agent 的统一框架。
- **并发安全性由协议保证**：工具白名单物理隔离读写权限，避免靠复杂锁机制兜底业务写冲突。

### 成本与限制

- 新增 `MovementAssessment` 模型及 `AgentJob.laneRaw`、`ConversationSession.kindRaw` 两个向后兼容字段，实施时必须同步 `SomaDataSchema`、`docs/engineering/database-schema.md`、数据备份/导出（`DataArchive`）与演示空间重置逻辑。
- `ConversationProcessingService`（或新拆出的 `WorkflowProcessingService`）需要明确持有双轨道 Task 生命周期与前台恢复逻辑，避免租约恢复和手动重试互相串扰。
- 远程执行模式（`AgentExecutionBackendKind.remote`）若需承载 `.workflow` 轨道，需在 `Server/` 同步校验只读工具集与 `lane` 字段；首期可明确限定动作评估视频分析沿用既有本机直连模型路径，再视需要放开远程。

## 验证

- **确定性单元测试（Quadrant 1）**：
  - `AgentJobLaneSchedulingTests`：验证 `.chat` 与 `.workflow` 轨道并发领取互不阻塞、`.chat` 仍保持严格 FIFO、单轨道失败/暂存不连带冻结另一轨道、旧库默认字段回退为 `.chat` / `.coach`。
  - `MovementAssessmentProjectionTests`：验证 Skills 初始化步骤计划、段 1 自动停在 `waitingForVideo`、事件原位刷新主 Session 概览卡且不新增消息、子会话复评对比同步更新摘要、失败保留已完成步骤与单步重试幂等。
  - `ConversationSessionVisibilityTests`：验证 `.workflow` 子会话绝不出现在日常历史会话列表与 `resolveForEntry` 中，删除评估正确级联清理。
- **模拟器与演示媒体集成验收**：
  - 使用 `Soma/Resources/DemoMedia` 演示视频验证完整链路：发起评估 → 拍前子会话追问机位 → 提交视频后立即返回主 Session 并发记餐 → 概览卡原位更新状态 → 回到评估页折叠计划头、补发第二段演示视频对比 → 在动作详情页回看历史评估记录。
  - 验证浅色/深色模式、动态字号、键盘弹出、安全区与 VoiceOver 标签，并执行 `make verify`。

## 参考

- [PRD 085 · Soma 0.0.40 教练历史查询、边界收口与独立异步评估](../prd/085-coach-history-and-async-assessment.md)
- [0.0.40 技术方案](../../.cursor/plans/2026-12-09-soma-0.0.40-tdd.md)
- [ADR 0000 · 0.0.37 及更早收口](0000-origin-through-0.0.11.md)
- [ReAct 协议](../react-agent.md)
- [远程 Job 协议](../engineering/agent-job-protocol.md)
- 相关源码：`Soma/Models/AgentJob.swift`、`Soma/Models/ConversationSession.swift`、`Soma/Services/Conversation/ConversationProcessingService.swift`
